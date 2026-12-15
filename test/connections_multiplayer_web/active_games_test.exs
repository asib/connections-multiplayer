defmodule ConnectionsMultiplayerWeb.ActiveGamesTest do
  # Other tests track players too, so these tests only look at their own
  # games in the application's list.
  use ExUnit.Case, async: true

  import ConnectionsMultiplayerWeb.Eventually

  alias ConnectionsMultiplayerWeb.ActiveGames
  alias ConnectionsMultiplayerWeb.Presence

  test "lists a game while it has players online, with each player once" do
    game_id = new_game_id()
    alice = online(game_id, "Alice-1", "bg-red-200")
    assert_eventually(fn -> players(game_id) == [%{id: "Alice-1", colour: "bg-red-200"}] end)

    # Bob has the game open in two tabs.
    bob_tabs = for _tab <- 1..2, do: online(game_id, "Bob-1", "bg-blue-200")

    assert_eventually(fn ->
      players(game_id) == [
        %{id: "Alice-1", colour: "bg-red-200"},
        %{id: "Bob-1", colour: "bg-blue-200"}
      ]
    end)

    leave(alice)
    leave(hd(bob_tabs))
    assert_eventually(fn -> players(game_id) == [%{id: "Bob-1", colour: "bg-blue-200"}] end)

    leave(List.last(bob_tabs))
    assert_eventually(fn -> players(game_id) == nil end)
  end

  test "puts the game whose first player arrived most recently first" do
    [older, newer] = [new_game_id(), new_game_id()]
    online(older, "Alice-1", "bg-red-200")
    assert_eventually(fn -> players(older) end)
    online(newer, "Bob-1", "bg-blue-200")
    assert_eventually(fn -> order(older, newer) == [newer, older] end)

    # More players arriving doesn't move a game up.
    online(older, "Carol-1", "bg-green-200")
    assert_eventually(fn -> length(players(older)) == 2 end)
    assert order(older, newer) == [newer, older]
  end

  test "tells subscribers the whole list whenever it changes" do
    :ok = ActiveGames.subscribe()
    game_id = new_game_id()
    alice = online(game_id, "Alice-1", "bg-red-200")
    assert_receive_games(&match?([%{id: "Alice-1"}], players(&1, game_id)))

    leave(alice)
    assert_receive_games(&(players(&1, game_id) == nil))
  end

  test "leaves out players tracked under topics other than a game's players" do
    voice_chat_only = new_game_id()
    game_id = new_game_id()
    track("voice_chat_players:#{voice_chat_only}", "Alice-1", %{id: "Alice-1", speaking?: false})
    online(game_id, "Bob-1", "bg-blue-200")

    # Presence reports the two topics in order, so once the game is listed,
    # the voice chat topic has been seen too.
    assert_eventually(fn -> players(game_id) end)
    refute Enum.any?(ActiveGames.list(), &String.ends_with?(&1.id, voice_chat_only))
  end

  defp new_game_id, do: "game-#{System.unique_integer([:positive])}"

  # Starts a stand-in for a player with the game open in one tab. The
  # stand-in is linked to the test, so the stand-in ends with the test.
  defp online(game_id, player, colour) do
    track("game:#{game_id}:online_users", player, %{id: player, colour: colour})
  end

  defp track(topic, player, meta) do
    pid = spawn_link(fn -> receive(do: (:leave -> :ok)) end)
    {:ok, _ref} = Presence.track(pid, topic, player, meta)
    pid
  end

  defp leave(pid), do: send(pid, :leave)

  defp players(game_id), do: players(ActiveGames.list(), game_id)

  defp players(games, game_id) do
    Enum.find_value(games, fn game -> game.id == game_id && game.players end)
  end

  defp order(older, newer) do
    for %{id: id} <- ActiveGames.list(), id in [older, newer], do: id
  end

  # Waits for a message with the whole list for which `fun` is true, skipping
  # the messages that other tests' players cause.
  defp assert_receive_games(fun) do
    receive do
      {ActiveGames, games} -> if fun.(games), do: :ok, else: assert_receive_games(fun)
    after
      1_000 -> flunk("no list of games matched")
    end
  end
end
