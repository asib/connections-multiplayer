defmodule ConnectionsMultiplayerWeb.VoiceChatPlayers do
  @moduledoc """
  Keeps a game page's `@voice_chat_players` assign up to date: the players in
  the game's voice chat, each with whether they are speaking, as
  `ConnectionsMultiplayerWeb.VoiceChat.players/1` returns them.

  The page shows the game's online users from a `:presences` stream, whose
  items are `ConnectionsMultiplayerWeb.Presence.list_online_users/1` entries.
  LiveView only renders a streamed item again when the item is inserted
  again, so whenever players join or leave voice chat, or start or stop
  speaking, this inserts their entries again, and their avatars render with
  the new `@voice_chat_players`.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4, connected?: 1, stream_insert: 3]

  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.VoiceChat
  alias Phoenix.Socket.Broadcast

  @doc """
  Assigns `@voice_chat_players` for the game `game_id`, and keeps it up to
  date once the LiveView is connected.

  Call it from the LiveView's `mount/3`.
  """
  @spec attach(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket, game_id) do
    players =
      if connected?(socket) do
        :ok = VoiceChat.subscribe_players(game_id)
        VoiceChat.players(game_id)
      else
        %{}
      end

    socket
    |> assign(:voice_chat_players, players)
    |> attach_hook(:voice_chat_players, :handle_info, &handle_info(&1, &2, game_id))
  end

  defp handle_info(%Broadcast{event: "presence_diff", topic: topic}, socket, game_id) do
    if topic == VoiceChat.players_topic(game_id) do
      {:halt, update_players(socket, game_id)}
    else
      {:cont, socket}
    end
  end

  defp handle_info(_message, socket, _game_id), do: {:cont, socket}

  defp update_players(socket, game_id) do
    old = socket.assigns.voice_chat_players
    new = VoiceChat.players(game_id)
    socket = assign(socket, :voice_chat_players, new)

    changed =
      for player <- Enum.uniq(Map.keys(old) ++ Map.keys(new)),
          Map.get(old, player) != Map.get(new, player),
          do: player

    Enum.reduce(changed, socket, fn player, socket ->
      case Presence.get_online_user(game_id, player) do
        nil -> socket
        presence -> stream_insert(socket, :presences, presence)
      end
    end)
  end
end
