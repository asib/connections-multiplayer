defmodule ConnectionsMultiplayerWeb.PlayerStandIn do
  @moduledoc """
  Stands in, in tests, for a player with a game open in one browser tab.
  """

  alias ConnectionsMultiplayerWeb.Presence

  @doc """
  Starts a process that tracks `player` as online in the game `game_id`, as
  `ConnectionsMultiplayerWeb.GameChannel` does, and returns the process. The
  process is linked to the caller, so the player leaves when the test ends,
  if not before.
  """
  def online(game_id, player, colour \\ "bg-red-200") do
    pid = spawn_link(fn -> receive(do: (:leave -> :ok)) end)

    {:ok, _ref} =
      Presence.track(pid, "game:#{game_id}:online_users", player, %{id: player, colour: colour})

    pid
  end

  @doc "Makes the player that `online/3` started leave the game."
  def leave(pid), do: send(pid, :leave)
end
