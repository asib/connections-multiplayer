defmodule ConnectionsMultiplayerWeb.VoiceChatPlayersHostLive do
  @moduledoc """
  Hosts `ConnectionsMultiplayerWeb.VoiceChatPlayers` in tests the way
  `PlayLive` does, without a game to load: it streams the game's online
  users, and marks each one who is in voice chat or speaking.
  """

  use ConnectionsMultiplayerWeb, :live_view

  alias ConnectionsMultiplayerWeb.Presence
  alias ConnectionsMultiplayerWeb.VoiceChatPlayers

  @impl true
  def mount(_params, %{"game_id" => game_id}, socket) do
    socket =
      socket
      |> stream(:presences, Presence.list_online_users(game_id))
      |> VoiceChatPlayers.attach(game_id)

    {:ok, socket, layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <ul id="online_users" phx-update="stream">
      <li
        :for={{dom_id, %{id: id}} <- @streams.presences}
        id={dom_id}
        data-avatar-id={id}
        data-in-voice-chat={Map.has_key?(@voice_chat_players, id)}
        data-speaking={@voice_chat_players[id] == true}
      >
      </li>
    </ul>
    """
  end
end
