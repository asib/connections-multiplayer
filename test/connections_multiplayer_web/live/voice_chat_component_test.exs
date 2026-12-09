defmodule ConnectionsMultiplayerWeb.VoiceChatComponentTest do
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias ConnectionsMultiplayerWeb.{VoiceChat, VoiceChatClient, VoiceChatHostLive}
  alias ExWebRTC.{ICECandidate, MediaStreamTrack, PeerConnection, SessionDescription}

  @connect_timeout 10_000

  setup %{conn: conn} do
    game_id = "game-#{System.unique_integer([:positive])}"
    session = %{"game_id" => game_id, "player" => "Duck-1", "test" => self()}
    {:ok, view, html} = live_isolated(conn, VoiceChatHostLive, session: session)

    # Send hook events to the component, as the hook's pushEventTo(this.el) does.
    %{view: with_target(view, "#voice-chat"), html: html, game_id: game_id}
  end

  test "starts with a button to join", %{html: html} do
    assert html =~ ~s(data-voice-chat-action="join")
    refute html =~ ~s(data-voice-chat-action="mute")
  end

  test "joining starts a peer for the player and relays its offer, tagged with the session", %{
    view: view,
    game_id: game_id
  } do
    html = render_hook(view, "join", %{"session" => "s1"})

    assert_push_event(view, "voice-chat:offer", %{
      session: "s1",
      offer: %{"type" => "offer", "mic_mid" => "0"}
    })

    assert [_peer] = VoiceChat.peers(game_id)
    assert VoiceChat.players(game_id) == %{"Duck-1" => false}
    assert html =~ "Connecting…"
    assert html =~ ~s(data-voice-chat-action="leave")
    assert html =~ ~s(data-voice-chat-action="mute")
  end

  test "connects the browser to its peer", %{view: view} do
    render_hook(view, "join", %{"session" => "s1"})
    assert_push_event(view, "voice-chat:offer", %{session: "s1", offer: offer})

    {:ok, pc} =
      PeerConnection.start_link(ice_servers: [], ice_ip_filter: &VoiceChatClient.ipv4?/1)

    answer = answer_offer(pc, offer)
    render_hook(view, "answer", %{"session" => "s1", "answer" => answer})

    relay_ice_until_connected(view, pc)

    assert eventually(fn -> not (render(view) =~ "Connecting…") end)
  end

  test "keeps the peer's messages from the LiveView, and lets the rest through", %{view: view} do
    render_hook(view, "join", %{"session" => "s1"})
    assert_push_event(view, "voice-chat:offer", %{session: "s1"})

    send(view.pid, :something_else)

    assert_receive {:host_received, :something_else}
    refute_received {:host_received, {:voice_chat, _peer, _message}}
  end

  test "leaving stops the peer", %{view: view, game_id: game_id} do
    peer = join(view, game_id, "s1")
    ref = Process.monitor(peer)

    html = render_hook(view, "leave", %{})

    assert_receive {:DOWN, ^ref, :process, ^peer, {:shutdown, :left}}
    assert html =~ ~s(data-voice-chat-action="join")
  end

  test "joining again replaces the peer and drops the old session's events", %{
    view: view,
    game_id: game_id
  } do
    old_peer = join(view, game_id, "s1")
    old_ref = Process.monitor(old_peer)

    new_peer = join(view, game_id, "s2")
    assert_receive {:DOWN, ^old_ref, :process, ^old_peer, {:shutdown, :left}}

    render_hook(view, "answer", %{"session" => "s1", "answer" => %{"type" => "answer"}})

    refute_push_event(view, "voice-chat:ended", %{session: "s1"})
    assert VoiceChat.peers(game_id) == [new_peer]
  end

  test "tells the browser when the connection fails", %{view: view, game_id: game_id} do
    peer = join(view, game_id, "s1")

    Process.exit(peer, {:shutdown, :connection_failed})

    assert_push_event(view, "voice-chat:ended", %{session: "s1", reason: "connection_failed"})

    # The game's LiveView has no clause for the peer's monitor message, so it
    # must not get one. It would have passed the message on before the push.
    refute_received {:host_received, {:voice_chat_peer_down, _ref, :process, _peer, _reason}}
  end

  test "tells the browser when voice chat is full, and the player once it gives up", %{
    view: view,
    game_id: game_id
  } do
    peer = join(view, game_id, "s1")

    Process.exit(peer, {:shutdown, :no_free_port})

    assert_push_event(view, "voice-chat:ended", %{session: "s1", reason: "full"})
    assert render_hook(view, "error", %{"reason" => "full"}) =~ "Voice chat is full right now."
  end

  @tag :capture_log
  test "drops the peer after an answer it can't use", %{view: view, game_id: game_id} do
    peer = join(view, game_id, "s1")
    ref = Process.monitor(peer)

    render_hook(view, "answer", %{"session" => "s1", "answer" => %{"type" => "answer"}})

    assert_push_event(view, "voice-chat:ended", %{session: "s1", reason: "error"})
    assert_receive {:DOWN, ^ref, :process, ^peer, _reason}
  end

  test "shows the microphone as muted", %{view: view} do
    render_hook(view, "join", %{"session" => "s1"})

    html = render_hook(view, "mute", %{"muted" => true})

    assert html =~ ~s(aria-pressed="true")
    assert html =~ "Unmute"
  end

  test "shows the microphone as muted when the browser rejoins muted", %{view: view} do
    html = render_hook(view, "join", %{"session" => "s1", "muted" => true})

    assert html =~ ~s(aria-pressed="true")
  end

  test "says why voice chat couldn't start", %{view: view} do
    assert render_hook(view, "error", %{"reason" => "microphone"}) =~
             "Couldn&#39;t use your microphone."
  end

  # The peer joins its game once it has set up its peer connection, and only
  # then makes its first offer, so wait for that offer before looking it up.
  defp join(view, game_id, session) do
    render_hook(view, "join", %{"session" => session})
    assert_push_event(view, "voice-chat:offer", %{session: ^session})
    [peer] = VoiceChat.peers(game_id)
    peer
  end

  defp answer_offer(pc, offer) do
    {mic_mid, offer} = Map.pop!(offer, "mic_mid")
    :ok = PeerConnection.set_remote_description(pc, SessionDescription.from_json(offer))

    mic = MediaStreamTrack.new(:audio, [MediaStreamTrack.generate_stream_id()])
    transceiver = pc |> PeerConnection.get_transceivers() |> Enum.find(&(&1.mid == mic_mid))
    :ok = PeerConnection.set_transceiver_direction(pc, transceiver.id, :sendonly)
    :ok = PeerConnection.replace_track(pc, transceiver.sender.id, mic)

    {:ok, answer} = PeerConnection.create_answer(pc)
    :ok = PeerConnection.set_local_description(pc, answer)
    SessionDescription.to_json(answer)
  end

  # Passes ICE candidates both ways, as the browser would, until the
  # browser's peer connection connects.
  defp relay_ice_until_connected(view, pc) do
    %{proxy: {ref, _topic, _pid}} = view

    receive do
      {:ex_webrtc, ^pc, {:ice_candidate, candidate}} ->
        render_hook(view, "ice", %{
          "session" => "s1",
          "candidate" => ICECandidate.to_json(candidate)
        })

        relay_ice_until_connected(view, pc)

      {^ref, {:push_event, "voice-chat:ice", %{session: "s1", candidate: candidate}}} ->
        :ok = PeerConnection.add_ice_candidate(pc, ICECandidate.from_json(candidate))
        relay_ice_until_connected(view, pc)

      {:ex_webrtc, ^pc, {:connection_state_change, :connected}} ->
        :ok
    after
      @connect_timeout -> flunk("the browser's peer connection never connected")
    end
  end

  defp eventually(fun, attempts_left \\ 100) do
    cond do
      fun.() ->
        true

      attempts_left == 0 ->
        false

      true ->
        Process.sleep(50)
        eventually(fun, attempts_left - 1)
    end
  end
end
