defmodule ConnectionsMultiplayerWeb.VoiceChatClient do
  @moduledoc """
  Stands in for a browser in voice chat tests.

  Each client starts a `ConnectionsMultiplayerWeb.VoiceChat.Peer` that it owns,
  and answers the peer's offers with a real `ExWebRTC.PeerConnection`, the way
  `assets/js/voice_chat.js` does in a browser: it sends its microphone on the
  transceiver the offer names, and receives every other player on the rest.

  The client reports what happens to the test process that started it:

    * `{:client_offer, client, sdp}` for every offer it answers.
    * `{:client_state, client, state}` when its peer connection changes state.
    * `{:client_rtp, client, track_id, payload}` for every packet it receives.
    * `{:peer_down, client, reason}` when its peer stops.
  """

  use GenServer

  alias ConnectionsMultiplayerWeb.VoiceChat.Peer
  alias ExWebRTC.{ICECandidate, MediaStreamTrack, PeerConnection, SessionDescription}

  @doc "The ICE IP filter tests use, set in `config/test.exs`."
  def ipv4?(ip), do: tuple_size(ip) == 4

  @doc """
  Starts a client for `player` in the voice chat of `game_id`.

  `peer_opts` go to `ConnectionsMultiplayerWeb.VoiceChat.Peer.start/3`.
  """
  def start_link(game_id, player \\ "player", peer_opts \\ []),
    do: GenServer.start_link(__MODULE__, {game_id, player, peer_opts, self()})

  @doc "Returns the client's peer."
  def peer(client), do: GenServer.call(client, :peer)

  @doc "Sends an audio packet with `payload` from the client's microphone."
  def send_audio(client, payload), do: GenServer.cast(client, {:send_audio, payload})

  @impl true
  def init({game_id, player, peer_opts, test}) do
    {:ok, pc} = PeerConnection.start_link(ice_servers: [], ice_ip_filter: &ipv4?/1)
    {:ok, peer} = Peer.start(game_id, player, [owner: self()] ++ peer_opts)
    Process.monitor(peer)

    mic = MediaStreamTrack.new(:audio, [MediaStreamTrack.generate_stream_id()])
    {:ok, %{test: test, pc: pc, peer: peer, mic: mic, sequence_number: 0}}
  end

  @impl true
  def handle_call(:peer, _from, state), do: {:reply, state.peer, state}

  @impl true
  def handle_cast({:send_audio, payload}, state) do
    packet =
      ExRTP.Packet.new(payload,
        payload_type: 111,
        sequence_number: state.sequence_number,
        timestamp: state.sequence_number * 960
      )

    :ok = PeerConnection.send_rtp(state.pc, state.mic.id, packet)
    {:noreply, %{state | sequence_number: state.sequence_number + 1}}
  end

  @impl true
  def handle_info({:voice_chat, peer, message}, %{peer: peer} = state) do
    handle_peer_message(message, state)
    {:noreply, state}
  end

  def handle_info({:ex_webrtc, pc, message}, %{pc: pc} = state) do
    handle_peer_connection_message(message, state)
    {:noreply, state}
  end

  def handle_info({:DOWN, _ref, :process, peer, reason}, %{peer: peer} = state) do
    report(state, {:peer_down, reason})
    {:noreply, state}
  end

  defp handle_peer_message({:offer, offer}, state) do
    {mic_mid, offer} = Map.pop!(offer, "mic_mid")
    :ok = PeerConnection.set_remote_description(state.pc, SessionDescription.from_json(offer))

    mic_transceiver =
      state.pc
      |> PeerConnection.get_transceivers()
      |> Enum.find(&(&1.mid == mic_mid))

    if mic_transceiver.sender.track == nil do
      :ok = PeerConnection.set_transceiver_direction(state.pc, mic_transceiver.id, :sendonly)
      :ok = PeerConnection.replace_track(state.pc, mic_transceiver.sender.id, state.mic)
    end

    {:ok, answer} = PeerConnection.create_answer(state.pc)
    :ok = PeerConnection.set_local_description(state.pc, answer)
    :ok = Peer.apply_answer(state.peer, SessionDescription.to_json(answer))

    report(state, {:client_offer, offer["sdp"]})
  end

  defp handle_peer_message({:ice_candidate, candidate}, state) do
    :ok = PeerConnection.add_ice_candidate(state.pc, ICECandidate.from_json(candidate))
  end

  defp handle_peer_message({:connection_state, _conn_state}, _state), do: :ok

  defp handle_peer_connection_message({:ice_candidate, candidate}, state) do
    Peer.add_ice_candidate(state.peer, ICECandidate.to_json(candidate))
  end

  defp handle_peer_connection_message({:connection_state_change, conn_state}, state) do
    report(state, {:client_state, conn_state})
  end

  defp handle_peer_connection_message({:rtp, track_id, _rid, packet}, state) do
    report(state, {:client_rtp, track_id, packet.payload})
  end

  defp handle_peer_connection_message(_message, _state), do: :ok

  defp report(state, message) do
    [tag | rest] = Tuple.to_list(message)
    send(state.test, List.to_tuple([tag, self() | rest]))
  end
end
