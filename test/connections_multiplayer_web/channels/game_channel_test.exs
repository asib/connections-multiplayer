defmodule ConnectionsMultiplayerWeb.GameChannelTest do
  use ConnectionsMultiplayerWeb.ChannelCase, async: true

  import ConnectionsMultiplayerWeb.Eventually

  alias ConnectionsMultiplayerWeb.GameChannel
  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.UserSocket

  setup do
    game_id = "game-#{System.unique_integer([:positive])}"
    %{game_id: game_id, topic: "game:#{game_id}:online_users"}
  end

  test "tracks a player with an avatar and colour the server gave out", %{
    game_id: game_id,
    topic: topic
  } do
    assert {:ok, _reply, _socket} =
             join_game(topic, %{"avatar" => "Nyan Cat-1234", "colour" => "bg-red-900"})

    assert_eventually(fn ->
      match?([%{id: "Nyan Cat-1234"}], Presence.list_online_users(game_id))
    end)
  end

  test "turns away an avatar or colour the server didn't give out", %{topic: topic} do
    for {avatar, colour} <- [
          {"Duck-1234", %{"a" => 1}},
          {"Duck-1234", "bg-black"},
          {"Duck", "bg-red-900"},
          {"Duck-12-34", "bg-red-900"},
          {"Unicorn-1234", "bg-red-900"},
          {"Duck-12x", "bg-red-900"},
          {7, "bg-red-900"}
        ] do
      assert {:error, _reason} = join_game(topic, %{"avatar" => avatar, "colour" => colour}),
             "accepted #{inspect(avatar)} with #{inspect(colour)}"
    end
  end

  defp join_game(topic, params) do
    UserSocket |> socket() |> subscribe_and_join(GameChannel, topic, params)
  end
end
