defmodule ConnectionsMultiplayerWeb.LobbyLiveTest do
  # Other tests have players in games too, so these tests only look at their
  # own game in the home page's list.
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ConnectionsMultiplayerWeb.Eventually
  import ConnectionsMultiplayerWeb.PlayerStandIn

  alias ConnectionsMultiplayerWeb.LobbyLive

  setup do
    %{game_id: "game-#{System.unique_integer([:positive])}"}
  end

  test "lists each game while it is being played", %{conn: conn, game_id: game_id} do
    {:ok, view, _html} = live(conn, ~p"/")
    refute has_element?(view, game_link(game_id))

    alice = online(game_id, "Alice-1")
    assert_eventually(fn -> has_element?(view, game_link(game_id), "1 player") end)
    bob = online(game_id, "Bob-1")
    assert_eventually(fn -> has_element?(view, game_link(game_id), "2 players") end)

    leave(alice)
    leave(bob)
    assert_eventually(fn -> not has_element?(view, game_link(game_id)) end)
  end

  test "shows the avatars of at most four of a game's players", %{conn: conn, game_id: game_id} do
    for player <- ["Alice-1", "Bob-1", "Carol-1", "Dave-1", "Erin-1"], do: online(game_id, player)
    {:ok, view, _html} = live(conn, ~p"/")

    assert_eventually(fn -> has_element?(view, game_link(game_id), "5 players") end)
    assert avatars(view, game_id) == ["Alice", "Bob", "Carol", "Dave"]
  end

  test "takes the viewer to a game when the viewer clicks it", %{conn: conn, game_id: game_id} do
    online(game_id, "Alice-1")
    {:ok, view, _html} = live(conn, ~p"/")
    assert_eventually(fn -> has_element?(view, game_link(game_id)) end)

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> element(game_link(game_id)) |> render_click()

    assert to == ~p"/#{game_id}"
  end

  test "counts the games being played, and the players in them, each player once" do
    alice = %{id: "Alice-1", colour: "bg-red-200"}
    bob = %{id: "Bob-1", colour: "bg-blue-200"}

    assert summary([%{id: "a", players: [alice, bob]}, %{id: "b", players: [bob]}]) ==
             "2 games are currently being played with 2 players online."

    assert summary([%{id: "a", players: [alice]}]) ==
             "1 game is currently being played with 1 player online."
  end

  defp game_link(game_id), do: ~s(a[href="/#{game_id}"])

  # The animals of the avatars in the game's link.
  defp avatars(view, game_id) do
    view
    |> render()
    |> Floki.parse_document!()
    |> Floki.find(game_link(game_id) <> " img")
    |> Floki.attribute("src")
    |> Enum.map(&Path.basename(&1, ".png"))
  end

  defp summary(games) do
    render_component(&LobbyLive.games_summary/1, games: games)
    |> Floki.parse_fragment!()
    |> Floki.text()
    |> String.split()
    |> Enum.join(" ")
  end
end
