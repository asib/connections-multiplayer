defmodule ConnectionsMultiplayerWeb.Speaking do
  @moduledoc """
  Keeps a game page's `@speaking` assign, the set of players speaking in the
  game's voice chat, up to date.

  The page shows the game's online users from a `:presences` stream, whose
  items are `ConnectionsMultiplayerWeb.Presence.list_online_users/1` entries.
  LiveView only renders a streamed item again when the item is inserted
  again, so whenever players start or stop speaking, this inserts their
  entries again, and their avatars render with the new `@speaking`.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, stream_insert: 3]

  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.VoiceChat
  alias Phoenix.Socket.Broadcast

  @doc """
  Assigns `@speaking` for the game `game_id`, and keeps it up to date once the
  LiveView is connected.

  Call it from the LiveView's `mount/3`.
  """
  @spec attach(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, game_id) do
    speaking =
      if connected?(socket) do
        :ok = VoiceChat.subscribe_players(game_id)
        speaking(game_id)
      else
        MapSet.new()
      end

    socket
    |> assign(:speaking, speaking)
    |> attach_hook(:speaking, :handle_info, &handle_info(&1, &2, game_id))
  end

  defp handle_info(%Broadcast{event: "presence_diff", topic: topic}, socket, game_id) do
    if topic == VoiceChat.players_topic(game_id) do
      {:halt, update_speaking(socket, game_id)}
    else
      {:cont, socket}
    end
  end

  defp handle_info(_message, socket, _game_id), do: {:cont, socket}

  defp update_speaking(socket, game_id) do
    speaking = speaking(game_id)
    changed = MapSet.symmetric_difference(socket.assigns.speaking, speaking)
    socket = assign(socket, :speaking, speaking)

    Enum.reduce(changed, socket, fn player, socket ->
      case Presence.get_online_user(game_id, player) do
        nil -> socket
        presence -> stream_insert(socket, :presences, presence)
      end
    end)
  end

  defp speaking(game_id) do
    for {player, true} <- VoiceChat.players(game_id), into: MapSet.new(), do: player
  end
end
