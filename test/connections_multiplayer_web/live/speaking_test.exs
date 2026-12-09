defmodule ConnectionsMultiplayerWeb.SpeakingTest do
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.SpeakingHostLive
  alias ConnectionsMultiplayerWeb.VoiceChat

  setup do
    game_id = "game-#{System.unique_integer([:positive])}"

    for player <- ["alice", "bob"] do
      {:ok, _ref} =
        Presence.track(self(), "game:#{game_id}:online_users", player, %{
          id: player,
          colour: "bg-red-200"
        })
    end

    %{game_id: game_id}
  end

  test "marks a player while they speak, and only them", %{conn: conn, game_id: game_id} do
    {:ok, view, _html} = live_isolated(conn, SpeakingHostLive, session: %{"game_id" => game_id})
    alice = join_voice_chat(game_id, "alice")
    _bob = join_voice_chat(game_id, "bob")

    set_speaking(alice, true)
    assert_eventually(fn -> speaking(view) == ["alice"] end)

    set_speaking(alice, false)
    assert_eventually(fn -> speaking(view) == [] end)
  end

  test "marks who is already speaking when the page opens", %{conn: conn, game_id: game_id} do
    alice = join_voice_chat(game_id, "alice")
    set_speaking(alice, true)

    {:ok, view, _html} = live_isolated(conn, SpeakingHostLive, session: %{"game_id" => game_id})

    assert speaking(view) == ["alice"]
  end

  test "stops marking a player who leaves voice chat mid-sentence", %{
    conn: conn,
    game_id: game_id
  } do
    {:ok, view, _html} = live_isolated(conn, SpeakingHostLive, session: %{"game_id" => game_id})
    alice = join_voice_chat(game_id, "alice")
    set_speaking(alice, true)
    assert_eventually(fn -> speaking(view) == ["alice"] end)

    Process.exit(alice, :kill)

    assert_eventually(fn -> speaking(view) == [] end)
  end

  # Stands in for a player's voice chat peer, which lists the player in the
  # voice chat and says when they speak.
  defp join_voice_chat(game_id, player) do
    test = self()

    peer =
      spawn(fn ->
        VoiceChat.join(game_id, player)
        send(test, :joined)

        receive_forever = fn receive_forever ->
          receive do
            {:speaking, speaking?} ->
              VoiceChat.set_speaking(game_id, player, speaking?)
              send(test, :set)
              receive_forever.(receive_forever)
          end
        end

        receive_forever.(receive_forever)
      end)

    assert_receive :joined
    peer
  end

  defp set_speaking(peer, speaking?) do
    send(peer, {:speaking, speaking?})
    assert_receive :set
  end

  defp speaking(view) do
    view
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.find("li[data-speaking]")
    |> Floki.attribute("data-avatar-id")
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
