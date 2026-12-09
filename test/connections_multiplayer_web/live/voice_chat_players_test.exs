defmodule ConnectionsMultiplayerWeb.VoiceChatPlayersTest do
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.VoiceChat
  alias ConnectionsMultiplayerWeb.VoiceChatPlayersHostLive

  setup do
    game_id = "game-#{System.unique_integer([:positive])}"

    for player <- ["Alice-1", "Bob-1", "Carol-1"] do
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
    alice = join_voice_chat(game_id, "Alice-1")
    _bob = join_voice_chat(game_id, "Bob-1")
    assert_eventually(fn -> showing(view, :badge) == ["Alice-1", "Bob-1"] end)
    assert showing(view, :ring) == []
    assert tooltip(view, "Bob-1") =~ "In voice chat"
    refute tooltip(view, "Carol-1") =~ "In voice chat"

    set_speaking(alice, true)
    assert_eventually(fn -> showing(view, :ring) == ["Alice-1"] end)

    # What screen readers read out for each avatar.
    assert image_text(view, "Alice-1") == "Anonymous Alice, speaking"
    assert image_text(view, "Bob-1") == "Anonymous Bob, in voice chat"
    assert image_text(view, "Carol-1") == "Anonymous Carol"

    set_speaking(alice, false)
    assert_eventually(fn -> showing(view, :ring) == [] end)
    assert showing(view, :badge) == ["Alice-1", "Bob-1"]
  end

  test "marks who is in voice chat, and speaking, when the page opens", %{
    conn: conn,
    game_id: game_id
  } do
    alice = join_voice_chat(game_id, "Alice-1")
    _bob = join_voice_chat(game_id, "Bob-1")
    set_speaking(alice, true)

    {:ok, view, _html} = open(conn, game_id)

    assert showing(view, :badge) == ["Alice-1", "Bob-1"]
    assert showing(view, :ring) == ["Alice-1"]
  end

  test "stops marking a player who leaves voice chat, even mid-sentence", %{
    conn: conn,
    game_id: game_id
  } do
    {:ok, view, _html} = open(conn, game_id)
    alice = join_voice_chat(game_id, "Alice-1")
    set_speaking(alice, true)
    assert_eventually(fn -> showing(view, :ring) == ["Alice-1"] end)

    send(alice, :leave)

    assert_eventually(fn -> showing(view, :badge) == [] end)
    assert showing(view, :ring) == []
  end

  # As after a reconnect, when a player's voice chat can rejoin before the
  # player is back online.
  test "leaves out players in voice chat who aren't online", %{conn: conn, game_id: game_id} do
    {:ok, view, _html} = open(conn, game_id)
    dave = join_voice_chat(game_id, "Dave-1")
    set_speaking(dave, true)

    # The page lists the voice chat again for each change, so once it shows
    # alice, it has seen dave too.
    _alice = join_voice_chat(game_id, "Alice-1")

    assert_eventually(fn -> showing(view, :badge) == ["Alice-1"] end)
    assert showing(view, :ring) == []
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

  # The players whose avatars show the microphone badge, or the speaking
  # ring, which data-speaking turns on.
  defp showing(view, mark) do
    view
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.find("#online_users li")
    |> Enum.filter(&shows?(&1, mark))
    |> Enum.flat_map(&Floki.attribute(&1, "data-avatar-id"))
    |> Enum.sort()
  end

  defp shows?(avatar, :badge), do: Floki.find(avatar, ".hero-microphone-micro") != []
  defp shows?(avatar, :ring), do: Floki.attribute(avatar, "data-speaking") != []

  defp image_text(view, player) do
    view
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.find(~s(li[data-avatar-id="#{player}"] img))
    |> Floki.attribute("alt")
    |> Enum.join()
  end

  defp tooltip(view, player) do
    view
    |> element(~s(li[data-avatar-id="#{player}"] [role="tooltip"]))
    |> render()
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
