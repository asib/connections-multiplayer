defmodule ConnectionsMultiplayerWeb.Presence do
  @moduledoc """
  Provides presence tracking to channels and processes.

  See the [`Phoenix.Presence`](https://hexdocs.pm/phoenix/Phoenix.Presence.html)
  docs for more details.
  """
  use Phoenix.Presence,
    otp_app: :connections_multiplayer,
    pubsub_server: ConnectionsMultiplayer.PubSub

  alias ConnectionsMultiplayerWeb.ActiveGames

  def init(_opts) do
    {:ok, %{}}
  end

  def fetch(_topic, presences) do
    for {key, %{metas: [meta | metas]}} <- presences, into: %{} do
      {key, %{metas: [meta | metas], id: meta.id}}
    end
  end

  def handle_metas(topic, %{joins: joins, leaves: leaves}, presences, state) do
    with {:ok, game_id} <- game_id(topic) do
      ActiveGames.update(
        game_id,
        for({id, [meta | _metas]} <- presences, do: %{id: id, colour: meta.colour})
      )
    end

    for {user_id, _presence} <- joins do
      user_data = %{id: user_id, metas: Map.fetch!(presences, user_id)}
      msg = {__MODULE__, {:join, user_data}}

      Phoenix.PubSub.local_broadcast(
        ConnectionsMultiplayer.PubSub,
        "game_room_channel_proxy:#{topic}",
        msg
      )
    end

    for {user_id, _presence} <- leaves do
      metas =
        case Map.fetch(presences, user_id) do
          {:ok, presence_metas} -> presence_metas
          :error -> []
        end

      user_data = %{id: user_id, metas: metas}
      msg = {__MODULE__, {:leave, user_data}}

      Phoenix.PubSub.local_broadcast(
        ConnectionsMultiplayer.PubSub,
        "game_room_channel_proxy:#{topic}",
        msg
      )
    end

    {:ok, state}
  end

  def list_online_users(game_id),
    do: list(online_users_topic(game_id)) |> Enum.map(fn {_id, presence} -> presence end)

  @doc """
  Returns the online user `id` in the game `game_id`, in the same form as
  `list_online_users/1`, or `nil` when the user isn't online.
  """
  def get_online_user(game_id, id) do
    case get_by_key(online_users_topic(game_id), id) do
      [] -> nil
      presence -> presence
    end
  end

  def subscribe(game_id),
    do:
      Phoenix.PubSub.subscribe(
        ConnectionsMultiplayer.PubSub,
        "game_room_channel_proxy:#{online_users_topic(game_id)}"
      )

  # The topic that ConnectionsMultiplayerWeb.GameChannel tracks a game's online
  # players under, and its inverse.
  defp online_users_topic(game_id), do: "game:#{game_id}:online_users"

  defp game_id("game:" <> rest) do
    if String.ends_with?(rest, ":online_users"),
      do: {:ok, String.replace_suffix(rest, ":online_users", "")},
      else: :error
  end

  defp game_id(_topic), do: :error
end
