defmodule ConnectionsMultiplayerWeb.VoiceChat.PeerTest do
  use ExUnit.Case, async: true

  import ConnectionsMultiplayerWeb.Eventually

  alias ConnectionsMultiplayerWeb.VoiceChat
  alias ConnectionsMultiplayerWeb.VoiceChat.Peer
  alias ConnectionsMultiplayerWeb.VoiceChatClient
  alias ExRTP.Packet.Extension.AudioLevel
  alias ExWebRTC.{PeerConnection, SessionDescription}
  alias Phoenix.Socket.Broadcast

  @connect_timeout 10_000

  setup do
    %{game_id: "game-#{System.unique_integer([:positive])}"}
  end

  describe "audio" do
    test "goes from each player to the others, but not back to the speaker", %{game_id: game_id} do
      alice = connect(game_id)
      bob = connect(game_id)

      assert_hears(bob, alice, "alice")
      assert_hears(alice, bob, "bob")

      refute_hears(alice, alice, "alice")
      refute_hears(bob, bob, "bob")
    end

    test "reaches a player who joins late, who is heard in turn", %{game_id: game_id} do
      alice = connect(game_id)
      bob = connect(game_id)
      carol = connect(game_id)

      assert_hears(carol, alice, "alice")
      assert_hears(carol, bob, "bob")
      assert_hears(alice, carol, "carol")
      assert_hears(bob, carol, "carol")
    end

    test "stays within its game", %{game_id: game_id} do
      alice = connect(game_id)
      bob = connect(game_id)
      stranger = connect("other-#{game_id}")

      assert_hears(bob, alice, "alice")

      refute_hears(stranger, alice, "alice")
    end
  end

  describe "speaking" do
    test "lists the player in voice chat, not speaking, once connected, until they leave", %{
      game_id: game_id
    } do
      {:ok, alice} = Peer.start(game_id, "alice")
      assert_receive {:voice_chat, ^alice, {:offer, _offer}}
      assert VoiceChat.players(game_id) == %{}

      connection_up(alice)
      assert VoiceChat.players(game_id) == %{"alice" => false}

      # As when the connection drops and comes back.
      connection_up(alice)
      assert VoiceChat.players(game_id) == %{"alice" => false}

      :ok = Peer.leave(alice)
      assert_eventually(fn -> VoiceChat.players(game_id) == %{} end)
    end

    test "starts while the microphone is loud, and stops once it has been quiet for a moment",
         %{game_id: game_id} do
      alice = speaker(game_id, "alice", speaking_hold: 200)

      speak(alice)
      assert VoiceChat.players(game_id)["alice"] == true

      hear(alice, 127)
      assert_eventually(fn -> VoiceChat.players(game_id)["alice"] == false end)
    end

    test "doesn't count a click, quiet packets or packets without a level", %{game_id: game_id} do
      alice = speaker(game_id, "alice")

      for _click <- 1..3 do
        hear(alice, 10)
        hear(alice, 10)
        hear(alice, 127)
        hear(alice, nil)
      end

      assert VoiceChat.players(game_id)["alice"] == false
    end

    test "stops even while the microphone clicks now and then", %{game_id: game_id} do
      alice = speaker(game_id, "alice", speaking_hold: 200)
      speak(alice)

      for _click <- 1..20 do
        hear(alice, 10)
        hear(alice, 127)
        Process.sleep(50)
      end

      assert VoiceChat.players(game_id)["alice"] == false
    end

    test "keeps speaking through the pauses between words", %{game_id: game_id} do
      alice = speaker(game_id, "alice", speaking_hold: 600)
      :ok = VoiceChat.subscribe_players(game_id)

      speak(alice)

      # A microphone keeps sending packets through a pause, at a quiet level.
      for _word <- 1..15 do
        hear(alice, 127)
        Process.sleep(100)
        speak(alice)
      end

      assert VoiceChat.players(game_id)["alice"] == true
      refute_received %Broadcast{payload: %{leaves: %{"alice" => %{metas: [%{speaking?: true}]}}}}

      assert_receive %Broadcast{payload: %{leaves: %{"alice" => %{metas: [%{speaking?: true}]}}}},
                     3_000
    end
  end

  describe "leaving" do
    test "renegotiates to stop sending the player who left", %{game_id: game_id} do
      alice = connect(game_id)
      bob = connect(game_id)
      assert_hears(alice, bob, "bob")
      flush_offers(alice)

      bob |> VoiceChatClient.peer() |> Peer.leave()

      assert_receive {:peer_down, ^bob, {:shutdown, :left}}
      assert_receive {:client_offer, ^alice, sdp}, @connect_timeout
      # A port of 0 rejects the m-line, which ends the browser's track.
      assert sdp =~ "m=audio 0 "
    end

    test "reuses the m-line of a player who left for the next to join", %{game_id: game_id} do
      alice = connect(game_id)
      bob = connect(game_id)
      assert_hears(alice, bob, "bob")
      flush_offers(alice)

      bob |> VoiceChatClient.peer() |> Peer.leave()
      assert_receive {:client_offer, ^alice, _sdp}, @connect_timeout
      carol = connect(game_id)

      assert_receive {:client_offer, ^alice, sdp}, @connect_timeout
      assert length(String.split(sdp, "m=audio")) - 1 == 2
      assert_hears(alice, carol, "carol")
    end

    test "does nothing when the peer has already stopped", %{game_id: game_id} do
      {:ok, peer} = Peer.start(game_id, "player")
      :ok = Peer.leave(peer)

      assert Peer.leave(peer) == :ok
      assert {:error, {:exit, _reason}} = Peer.apply_answer(peer, %{})
    end
  end

  describe "stopping" do
    test "happens when the owner exits, and stops the peer connection", %{game_id: game_id} do
      owner = spawn(fn -> Process.sleep(:infinity) end)
      {:ok, peer} = Peer.start(game_id, "player", owner: owner)
      %{pc: pc} = :sys.get_state(peer)
      peer_ref = Process.monitor(peer)
      pc_ref = Process.monitor(pc)

      Process.exit(owner, :kill)

      assert_receive {:DOWN, ^peer_ref, :process, ^peer, {:shutdown, :owner_down}}
      assert_receive {:DOWN, ^pc_ref, :process, ^pc, _reason}
    end

    test "happens when the peer connection fails, after telling the owner", %{game_id: game_id} do
      {:ok, peer} = Peer.start(game_id, "player")
      %{pc: pc} = :sys.get_state(peer)
      ref = Process.monitor(peer)

      send(peer, {:ex_webrtc, pc, {:connection_state_change, :failed}})

      assert_receive {:voice_chat, ^peer, {:connection_state, :failed}}
      assert_receive {:DOWN, ^ref, :process, ^peer, {:shutdown, :connection_failed}}
    end

    @tag :capture_log
    test "happens when every port the peer may use is taken", %{game_id: game_id} do
      {:ok, socket} = :gen_udp.open(0)
      {:ok, port} = :inet.port(socket)

      pc_opts = [
        ice_servers: [],
        ice_ip_filter: &VoiceChatClient.ipv4?/1,
        ice_port_range: port..port
      ]

      {:ok, peer} = Peer.start(game_id, "player", peer_connection: pc_opts)
      ref = Process.monitor(peer)

      assert_receive {:DOWN, ^ref, :process, ^peer, {:shutdown, :no_free_port}}
    end
  end

  describe "signaling" do
    test "offers a transceiver for the microphone first", %{game_id: game_id} do
      {:ok, peer} = Peer.start(game_id, "player")

      assert_receive {:voice_chat, ^peer,
                      {:offer, %{"type" => "offer", "mic_mid" => "0"} = offer}}

      assert offer["sdp"] =~ "a=recvonly"
    end

    test "rejects an answer that isn't one", %{game_id: game_id} do
      {:ok, peer} = Peer.start(game_id, "player")
      assert_receive {:voice_chat, ^peer, {:offer, _offer}}

      assert Peer.apply_answer(peer, %{"type" => "offer", "sdp" => "v=0"}) ==
               {:error, {:expected, "answer"}}

      assert Peer.apply_answer(peer, %{"sdp" => "v=0"}) == {:error, {:expected, "answer"}}
      assert {:error, _reason} = Peer.apply_answer(peer, %{"type" => "answer", "sdp" => "v=0"})
      assert Process.alive?(peer)
    end

    test "ignores ICE candidates it can't use", %{game_id: game_id} do
      {:ok, peer} = Peer.start(game_id, "player")

      Peer.add_ice_candidate(peer, %{"not" => "a candidate"})
      Peer.add_ice_candidate(peer, %{"candidate" => "candidate:1 1 UDP 1 10.0.0.1 9 typ host"})

      # Before the browser has answered.
      Peer.add_ice_candidate(peer, %{
        "candidate" => "candidate:1 1 UDP 1 10.0.0.1 9 typ host",
        "sdpMid" => "0",
        "sdpMLineIndex" => 0
      })

      assert %{} = :sys.get_state(peer)
    end

    # ExICE fails a connection once the other side has ended its candidates and
    # every pair has failed. If the peer passed the browser's end of candidates
    # on, the connection would fail as soon as the check to the unreachable
    # candidate timed out, after 2 seconds, instead of after ExICE's own 10.
    test "keeps waiting for the browser's checks after the browser ends its candidates", %{
      game_id: game_id
    } do
      {:ok, peer} = Peer.start(game_id, "player")
      assert_receive {:voice_chat, ^peer, {:offer, offer}}

      {:ok, browser} =
        PeerConnection.start_link(ice_servers: [], ice_ip_filter: &VoiceChatClient.ipv4?/1)

      offer = offer |> Map.delete("mic_mid") |> SessionDescription.from_json()
      :ok = PeerConnection.set_remote_description(browser, offer)
      {:ok, answer} = PeerConnection.create_answer(browser)
      :ok = PeerConnection.set_local_description(browser, answer)
      :ok = Peer.apply_answer(peer, SessionDescription.to_json(answer))

      # A candidate the server can't reach, as phones on mobile networks
      # usually offer, then the end of candidates.
      for candidate <- ["candidate:1 1 UDP 2122260223 192.0.2.1 9 typ host", ""] do
        Peer.add_ice_candidate(peer, %{
          "candidate" => candidate,
          "sdpMid" => "0",
          "sdpMLineIndex" => 0
        })
      end

      refute_receive {:voice_chat, ^peer, {:connection_state, :failed}}, 2_500
    end
  end

  defp connect(game_id) do
    {:ok, client} = VoiceChatClient.start_link(game_id)
    assert_receive {:client_state, ^client, :connected}, @connect_timeout
    client
  end

  # ExWebRTC's PeerConnection.send_rtp/3 replaces a packet's header extensions
  # with its own, so a client can't send audio levels the way browsers do.
  # Instead, these tests start a peer with no client to connect to, and hand
  # the peer packets the way the peer's PeerConnection does, with the audio
  # level extension at the id from the peer's offer.
  defp speaker(game_id, player, peer_opts \\ []) do
    {:ok, peer} = Peer.start(game_id, player, peer_opts)
    assert_receive {:voice_chat, ^peer, {:offer, %{"sdp" => sdp}}}
    connection_up(peer)
    [_line, id] = Regex.run(~r{^a=extmap:(\d+) urn:ietf:params:rtp-hdrext:ssrc-audio-level}m, sdp)

    %{pc: pc, mic_track_id: track_id} = :sys.get_state(peer)
    %{peer: peer, pc: pc, track_id: track_id, level_id: String.to_integer(id)}
  end

  # Tells the peer that the peer's connection is up, as the peer's
  # PeerConnection does, and waits for the peer to handle the news.
  defp connection_up(peer) do
    %{pc: pc} = :sys.get_state(peer)
    send(peer, {:ex_webrtc, pc, {:connection_state_change, :connected}})
    :sys.get_state(peer)
  end

  # Gives the speaker's peer a packet with the audio level `level`, or with no
  # level when `level` is nil, and waits for the peer to handle it.
  defp hear(speaker, level) do
    packet = ExRTP.Packet.new("audio", payload_type: 111)

    packet =
      if level do
        extension = false |> AudioLevel.new(level) |> AudioLevel.to_raw(speaker.level_id)
        ExRTP.Packet.add_extension(packet, extension)
      else
        packet
      end

    send(speaker.peer, {:ex_webrtc, speaker.pc, {:rtp, speaker.track_id, nil, packet}})
    :sys.get_state(speaker.peer)
  end

  # A syllable's worth of loud packets.
  defp speak(speaker), do: for(_packet <- 1..5, do: hear(speaker, 20))

  # Keeps the speaker talking for a while, so that a packet wrongly on its way
  # to the listener has time to arrive.
  defp refute_hears(listener, speaker, payload) do
    for _packet <- 1..5 do
      VoiceChatClient.send_audio(speaker, payload)
      Process.sleep(50)
    end

    refute_receive {:client_rtp, ^listener, _track, ^payload}, 200
  end

  defp flush_offers(client) do
    receive do
      {:client_offer, ^client, _sdp} -> flush_offers(client)
    after
      0 -> :ok
    end
  end

  # The listener's track for the speaker only carries audio once the
  # listener's latest offer has been answered, so keep speaking until the
  # listener hears it.
  defp assert_hears(listener, speaker, payload, attempts_left \\ 200) do
    VoiceChatClient.send_audio(speaker, payload)

    receive do
      {:client_rtp, ^listener, _track, ^payload} -> :ok
    after
      50 ->
        if attempts_left > 0 do
          assert_hears(listener, speaker, payload, attempts_left - 1)
        else
          flunk("#{inspect(listener)} never heard #{inspect(payload)}")
        end
    end
  end
end
