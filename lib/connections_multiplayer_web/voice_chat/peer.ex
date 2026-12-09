defmodule ConnectionsMultiplayerWeb.VoiceChat.Peer do
  @moduledoc """
  One player's connection to a game's voice chat.

  The server forwards audio between players: each player in a game's voice
  chat has one `ExWebRTC.PeerConnection`, owned by a `Peer` process. The peer
  connection receives the player's microphone on one transceiver, and sends
  every other player's audio to the player on a track per player. Peers in the
  same game find each other through `ConnectionsMultiplayerWeb.VoiceChat` and
  pass audio packets to each other over `Phoenix.PubSub`.

  The server makes every offer and the browser only ever answers, so the two
  sides never send offers at the same time. Whenever players join or leave,
  the peer connection asks to renegotiate with a `:negotiation_needed`
  message. `ExWebRTC.PeerConnection` only sends that message while no offer is
  waiting for an answer, which queues renegotiations behind each other.

  The peer sends its owner (the player's LiveView) `{:voice_chat, peer, message}`
  tuples, where the message is one of:

    * `{:offer, offer}`: an SDP offer as JSON, for the browser to answer. The
      offer's `"mic_mid"` names the transceiver the browser should send its
      microphone on.
    * `{:ice_candidate, candidate}`: an ICE candidate as JSON.
    * `{:connection_state, state}`: the peer connection's new state.

  The peer stops when its owner exits, when the browser leaves, when the peer
  connection fails, or with `{:shutdown, :no_free_port}` when every UDP port
  it may use is taken. The owner should monitor the peer to find out.

  ## Listing and speaking

  Once the peer connection first reports `:connected`, the peer lists its
  player in the game's voice chat with
  `ConnectionsMultiplayerWeb.VoiceChat.list_player/2`, so that a player whose
  connection never comes up is never shown as in voice chat. The peer then
  tells the rest of the game when the player is speaking, through
  `ConnectionsMultiplayerWeb.VoiceChat.set_speaking/3`. Browsers measure how
  loud each audio packet is, and put the level in an RTP header extension
  (RFC 6464) that the peer asks for in its offers. Only a few loud packets in
  a row count as sound, so that a click, a knock or a keystroke near the
  microphone doesn't. The player starts speaking at the first sound, and
  stops once there has been no sound for the `:speaking_hold` option's time,
  so that the pauses between words don't count either. A muted browser sends
  silence, or nothing at all, so a muted player is never speaking.
  """

  use GenServer, restart: :temporary

  require Logger

  alias ConnectionsMultiplayerWeb.VoiceChat
  alias ExRTP.Packet.Extension.AudioLevel
  alias ExWebRTC.{ICECandidate, MediaStreamTrack, PeerConnection, SessionDescription}
  alias ExWebRTC.PeerConnection.Configuration

  @audio_level_uri "urn:ietf:params:rtp-hdrext:ssrc-audio-level"

  # Audio levels run from 0, the loudest, to 127, silence. Each is how many
  # decibels a packet is below the loudest a packet can be. A packet at
  # @speaking_level or louder counts as loud.
  @speaking_level 40
  @speaking_onset 3
  @speaking_hold 500

  @type message() ::
          {:offer, map()}
          | {:ice_candidate, map()}
          | {:connection_state, PeerConnection.connection_state()}

  ## API

  @doc """
  Starts a peer for `player` in the voice chat of `game_id`, under the voice
  chat's supervisor.

  ## Options

    * `:owner` - the process to signal and to stop with. Defaults to the caller.
    * `:peer_connection` - options for `ExWebRTC.PeerConnection.start_link/1`.
      Defaults to `ConnectionsMultiplayerWeb.VoiceChat.peer_connection_options/0`.
    * `:speaking_hold` - how long, in milliseconds, the microphone has to be
      quiet before the player stops speaking. Defaults to #{@speaking_hold}.
  """
  @spec start(String.t(), String.t(), Keyword.t()) :: DynamicSupervisor.on_start_child()
  def start(game_id, player, opts \\ []) do
    opts =
      opts
      |> Keyword.put(:game_id, game_id)
      |> Keyword.put(:player, player)
      |> Keyword.put_new(:owner, self())
      |> Keyword.put_new_lazy(:peer_connection, &VoiceChat.peer_connection_options/0)

    DynamicSupervisor.start_child(VoiceChat.PeerSupervisor, {__MODULE__, opts})
  end

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @doc """
  Applies the browser's answer to the peer's latest offer.

  The answer is a JSON map such as the browser's `RTCSessionDescription.toJSON()`.
  """
  @spec apply_answer(GenServer.server(), map()) :: :ok | {:error, term()}
  def apply_answer(peer, answer) do
    GenServer.call(peer, {:apply_answer, answer})
  catch
    # The peer stopped before it could take the answer.
    :exit, reason -> {:error, {:exit, reason}}
  end

  @doc """
  Adds one of the browser's ICE candidates.

  The candidate is a JSON map such as the browser's `RTCIceCandidate.toJSON()`.
  """
  @spec add_ice_candidate(GenServer.server(), map()) :: :ok
  def add_ice_candidate(peer, candidate),
    do: GenServer.cast(peer, {:add_ice_candidate, candidate})

  @doc """
  Stops the peer, which removes the player from the voice chat.

  Does nothing if the peer has already stopped.
  """
  @spec leave(GenServer.server()) :: :ok
  def leave(peer) do
    GenServer.stop(peer, {:shutdown, :left})
  catch
    :exit, _reason -> :ok
  end

  ## Callbacks

  @impl true
  def init(opts) do
    owner = Keyword.fetch!(opts, :owner)
    Process.monitor(owner)

    state = %{
      game_id: Keyword.fetch!(opts, :game_id),
      player: Keyword.fetch!(opts, :player),
      owner: owner,
      pc: nil,
      mic_transceiver_id: nil,
      mic_track_id: nil,
      # Whether the peer connection has found an address and port to use.
      candidate?: false,
      # Other peers in the game, by pid, each with the transceiver that
      # carries their audio to this player and the monitor that tells us they
      # left.
      others: %{},
      # The id of the audio level header extension, from the first offer.
      audio_level_id: nil,
      # Whether the peer has listed its player in the voice chat, which it
      # does once the connection first comes up.
      listed?: false,
      speaking?: false,
      # How many loud packets have arrived in a row, and when the last sound
      # (@speaking_onset or more loud packets in a row) did.
      loud_packets: 0,
      loud_at: nil,
      speaking_hold: Keyword.get(opts, :speaking_hold, @speaking_hold)
    }

    # A new peer connection generates its DTLS key and certificate, which
    # takes about 100ms. Doing that here would hold up the supervisor, and
    # with it every other player joining voice chat.
    {:ok, state, {:continue, {:start_peer_connection, Keyword.fetch!(opts, :peer_connection)}}}
  end

  @impl true
  def handle_continue({:start_peer_connection, pc_opts}, state) do
    rtp_header_extensions =
      Configuration.default_rtp_header_extensions() ++ [%{type: :audio, uri: @audio_level_uri}]

    {:ok, pc} =
      pc_opts
      |> Keyword.put_new(:rtp_header_extensions, rtp_header_extensions)
      |> PeerConnection.start_link()

    {:ok, mic} = PeerConnection.add_transceiver(pc, :audio, direction: :recvonly)
    state = %{state | pc: pc, mic_transceiver_id: mic.id, mic_track_id: mic.receiver.track.id}

    others = VoiceChat.join(state.game_id)
    {:noreply, Enum.reduce(others, state, &add_other(&2, &1))}
  end

  @impl true
  def handle_call({:apply_answer, answer}, _from, state) do
    reply =
      with {:ok, answer} <- parse_session_description(answer, "answer") do
        PeerConnection.set_remote_description(state.pc, answer)
      end

    {:reply, reply, state}
  end

  @impl true
  def handle_cast({:add_ice_candidate, candidate}, state) do
    case parse_ice_candidate(candidate) do
      # Leave end-of-candidates out. Mobile browsers often offer only
      # candidates the server can't reach, and the server only learns the
      # address that works when the browser's checks arrive. Ending
      # candidates before then would fail ICE straight away.
      {:ok, %ICECandidate{candidate: ""}} ->
        :ok

      {:ok, candidate} ->
        with {:error, reason} <- PeerConnection.add_ice_candidate(state.pc, candidate) do
          Logger.debug("Voice chat: ignoring ICE candidate: #{inspect(reason)}")
        end

      :error ->
        Logger.debug("Voice chat: ignoring malformed ICE candidate: #{inspect(candidate)}")
    end

    {:noreply, state}
  end

  @impl true
  def handle_info({:ex_webrtc, pc, message}, %{pc: pc} = state) do
    handle_peer_connection_message(message, state)
  end

  def handle_info({:ex_webrtc, _old_pc, _message}, state), do: {:noreply, state}

  def handle_info({:voice_chat_rtp, from, packet}, state) do
    case state.others do
      %{^from => %{track_id: track_id}} -> PeerConnection.send_rtp(state.pc, track_id, packet)
      %{} -> :ok
    end

    {:noreply, state}
  end

  def handle_info({:voice_chat_joined, other}, state) do
    {:noreply, add_other(state, other)}
  end

  def handle_info(:speaking_check, state) do
    quiet_for = System.monotonic_time(:millisecond) - state.loud_at

    if quiet_for >= state.speaking_hold do
      :ok = VoiceChat.set_speaking(state.game_id, state.player, false)
      {:noreply, %{state | speaking?: false, loud_packets: 0}}
    else
      Process.send_after(self(), :speaking_check, state.speaking_hold - quiet_for)
      {:noreply, state}
    end
  end

  def handle_info({:DOWN, _ref, :process, owner, _reason}, %{owner: owner} = state) do
    {:stop, {:shutdown, :owner_down}, state}
  end

  def handle_info({:DOWN, _ref, :process, other, _reason}, state) do
    {:noreply, remove_other(state, other)}
  end

  @impl true
  def terminate(_reason, %{pc: nil}), do: :ok

  def terminate(_reason, state) do
    # The peer connection is linked to this process, but a `:normal` exit
    # wouldn't stop it, so stop it here.
    PeerConnection.stop(state.pc)
  catch
    :exit, _reason -> :ok
  end

  ## Peer connection messages

  defp handle_peer_connection_message(:negotiation_needed, state) do
    {:ok, offer} = PeerConnection.create_offer(state.pc)
    :ok = PeerConnection.set_local_description(state.pc, offer)

    # The browser answers with the offer's extension ids, which stay the same
    # in later offers.
    state = %{state | audio_level_id: state.audio_level_id || audio_level_id(offer.sdp)}

    offer =
      offer
      |> SessionDescription.to_json()
      |> Map.put("mic_mid", mic_mid(state))

    notify(state, {:offer, offer})
    {:noreply, state}
  end

  defp handle_peer_connection_message({:ice_candidate, candidate}, state) do
    notify(state, {:ice_candidate, ICECandidate.to_json(candidate)})
    {:noreply, %{state | candidate?: true}}
  end

  # When every port in `ice_port_range` is taken, the peer connection gathers
  # no candidates. Without candidates it never even starts checking, so it
  # would never fail either, and the player would wait for good. ExICE sends
  # its candidates before it says gathering is complete. A full range is the
  # likely cause, so the player is told voice chat is full, but ExICE also
  # gathers nothing when no address passes `ice_ip_filter`.
  defp handle_peer_connection_message({:ice_gathering_state_change, :complete}, state)
       when not state.candidate? do
    Logger.warning(
      "Voice chat: found no UDP port and address for a player in game #{state.game_id}. " <>
        "Either every port in ice_port_range is in use, " <>
        "or no network address passes ice_ip_filter."
    )

    {:stop, {:shutdown, :no_free_port}, state}
  end

  defp handle_peer_connection_message({:rtp, track_id, _rid, packet}, state)
       when track_id == state.mic_track_id do
    VoiceChat.broadcast_rtp(state.game_id, packet)
    {:noreply, hear(state, packet)}
  end

  defp handle_peer_connection_message({:connection_state_change, conn_state}, state) do
    notify(state, {:connection_state, conn_state})

    case conn_state do
      :connected -> {:noreply, list_player(state)}
      :failed -> {:stop, {:shutdown, :connection_failed}, state}
      :closed -> {:stop, {:shutdown, :connection_closed}, state}
      _other -> {:noreply, state}
    end
  end

  defp handle_peer_connection_message(_message, state), do: {:noreply, state}

  # Until the connection is up, the player can't hear or be heard, so the
  # player isn't listed in the voice chat. No audio arrives before then
  # either, so the player can't start speaking unlisted. A connection can
  # come back up after dropping, which mustn't list the player twice.
  defp list_player(%{listed?: true} = state), do: state

  defp list_player(state) do
    :ok = VoiceChat.list_player(state.game_id, state.player)
    %{state | listed?: true}
  end

  ## Speaking

  defp hear(state, packet) do
    if loud?(state, packet) do
      state = %{state | loud_packets: state.loud_packets + 1}

      cond do
        state.loud_packets < @speaking_onset -> state
        state.speaking? -> %{state | loud_at: System.monotonic_time(:millisecond)}
        true -> start_speaking(state)
      end
    else
      %{state | loud_packets: 0}
    end
  end

  defp loud?(%{audio_level_id: nil}, _packet), do: false

  defp loud?(state, packet) do
    with {:ok, extension} <- ExRTP.Packet.fetch_extension(packet, state.audio_level_id),
         {:ok, %AudioLevel{level: level}} <- AudioLevel.from_raw(extension) do
      level <= @speaking_level
    else
      _no_level -> false
    end
  end

  defp start_speaking(state) do
    :ok = VoiceChat.set_speaking(state.game_id, state.player, true)
    Process.send_after(self(), :speaking_check, state.speaking_hold)
    %{state | speaking?: true, loud_at: System.monotonic_time(:millisecond)}
  end

  defp audio_level_id(sdp) do
    case Regex.run(~r{^a=extmap:(\d+)(?:/\w+)? #{Regex.escape(@audio_level_uri)}}m, sdp) do
      [_line, id] -> String.to_integer(id)
      nil -> nil
    end
  end

  ## Helpers

  defp add_other(state, other) when other == self(), do: state

  defp add_other(state, other) when is_map_key(state.others, other), do: state

  defp add_other(state, other) do
    stream_id = MediaStreamTrack.generate_stream_id()
    track = MediaStreamTrack.new(:audio, [stream_id])
    {:ok, transceiver} = PeerConnection.add_transceiver(state.pc, track, direction: :sendonly)

    other_state = %{
      track_id: track.id,
      transceiver_id: transceiver.id,
      monitor: Process.monitor(other)
    }

    put_in(state.others[other], other_state)
  end

  defp remove_other(state, other) do
    case Map.pop(state.others, other) do
      {nil, _others} ->
        state

      {%{transceiver_id: transceiver_id, monitor: monitor}, others} ->
        Process.demonitor(monitor, [:flush])
        # Stopping the transceiver, rather than only removing its track, frees
        # its m-line for the next player to join, so players who come and go
        # don't make every offer grow.
        :ok = PeerConnection.stop_transceiver(state.pc, transceiver_id)
        %{state | others: others}
    end
  end

  defp mic_mid(state) do
    state.pc
    |> PeerConnection.get_transceivers()
    |> Enum.find_value(fn transceiver ->
      transceiver.id == state.mic_transceiver_id && transceiver.mid
    end)
  end

  defp notify(state, message), do: send(state.owner, {:voice_chat, self(), message})

  defp parse_session_description(%{"type" => type, "sdp" => sdp} = json, type)
       when is_binary(sdp) do
    {:ok, SessionDescription.from_json(json)}
  end

  defp parse_session_description(_json, type), do: {:error, {:expected, type}}

  defp parse_ice_candidate(%{"candidate" => candidate} = json) when is_binary(candidate) do
    {:ok, ICECandidate.from_json(json)}
  rescue
    _error -> :error
  end

  defp parse_ice_candidate(_json), do: :error
end
