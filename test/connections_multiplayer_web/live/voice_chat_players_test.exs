defmodule ConnectionsMultiplayerWeb.VoiceChatPlayersTest do
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.VoiceChat
  alias ConnectionsMultiplayerWeb.VoiceChatPlayersHostLive

  setup do
    game_id = "game-#{System.unique_integer([:positive])}"

    for player <- ["alice", "bob", "carol"] do
      {:ok, _ref} =
        Presence.track(self(), "game:#{game_id}:online_users", player, %{
          id: player,
          colour: "bg-red-200"
        })
    end

    %{game_id: game_id}
  end

  test "marks the players in voice chat, and which of them are speaking", %{
    conn: conn,
    game_id: game_id
  } do
    {:ok, view, _html} = open(conn, game_id)
    alice = join_voice_chat(game_id, "alice")
    _bob = join_voice_chat(game_id, "bob")
    assert_eventually(fn -> marked(view, "in-voice-chat") == ["alice", "bob"] end)
    assert marked(view, "speaking") == []

    set_speaking(alice, true)
    assert_eventually(fn -> marked(view, "speaking") == ["alice"] end)

    set_speaking(alice, false)
    assert_eventually(fn -> marked(view, "speaking") == [] end)
    assert marked(view, "in-voice-chat") == ["alice", "bob"]
  end

  test "marks who is in voice chat, and speaking, when the page opens", %{
    conn: conn,
    game_id: game_id
  } do
    alice = join_voice_chat(game_id, "alice")
    _bob = join_voice_chat(game_id, "bob")
    set_speaking(alice, true)

    {:ok, view, _html} = open(conn, game_id)

    assert marked(view, "in-voice-chat") == ["alice", "bob"]
    assert marked(view, "speaking") == ["alice"]
  end

  test "stops marking a player who leaves voice chat, even mid-sentence", %{
    conn: conn,
    game_id: game_id
  } do
    {:ok, view, _html} = open(conn, game_id)
    alice = join_voice_chat(game_id, "alice")
    set_speaking(alice, true)
    assert_eventually(fn -> marked(view, "speaking") == ["alice"] end)

    send(alice, :leave)

    assert_eventually(fn -> marked(view, "in-voice-chat") == [] end)
    assert marked(view, "speaking") == []
  end

  # As after a reconnect, when a player's voice chat can rejoin before the
  # player is back online.
  test "leaves out players in voice chat who aren't online", %{conn: conn, game_id: game_id} do
    {:ok, view, _html} = open(conn, game_id)
    dave = join_voice_chat(game_id, "dave")
    set_speaking(dave, true)

    # The page lists the voice chat again for each change, so once it shows
    # alice, it has seen dave too.
    _alice = join_voice_chat(game_id, "alice")

    assert_eventually(fn -> marked(view, "in-voice-chat") == ["alice"] end)
    assert marked(view, "speaking") == []
  end

  defp open(conn, game_id),
    do: live_isolated(conn, VoiceChatPlayersHostLive, session: %{"game_id" => game_id})

  # Stands in for a player's voice chat peer, which lists the player in the
  # voice chat, says when they speak, and leaves by exiting. Linked, the
  # stand-in exits with the test.
  defp join_voice_chat(game_id, player) do
    test = self()

    peer =
      spawn_link(fn ->
        VoiceChat.join(game_id, player)
        send(test, :joined)

        loop = fn loop ->
          receive do
            {:speaking, speaking?} ->
              VoiceChat.set_speaking(game_id, player, speaking?)
              send(test, :set)
              loop.(loop)

            :leave ->
              :ok
          end
        end

        loop.(loop)
      end)

    assert_receive :joined
    peer
  end

  defp set_speaking(peer, speaking?) do
    send(peer, {:speaking, speaking?})
    assert_receive :set
  end

  # The players whose avatars have the data attribute `data-<mark>`.
  defp marked(view, mark) do
    view
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.find("li[data-#{mark}]")
    |> Floki.attribute("data-avatar-id")
    |> Enum.sort()
  end

  defp assert_eventually(fun, attempts_left \\ 100) do
    cond do
      fun.() ->
        :ok

      attempts_left > 0 ->
        Process.sleep(20)
        assert_eventually(fun, attempts_left - 1)

      true ->
        flunk("the condition never held")
    end
  end
end
