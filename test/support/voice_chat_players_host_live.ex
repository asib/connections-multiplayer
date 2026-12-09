defmodule ConnectionsMultiplayerWeb.VoiceChatPlayersHostLive do
  @moduledoc """
  Hosts `ConnectionsMultiplayerWeb.VoiceChatPlayers` in tests the way
  `PlayLive` does, without a game to load: it streams the game's online
  users, and renders each one's avatar as the game page does.
  """

  use ConnectionsMultiplayerWeb, :live_view

  import ConnectionsMultiplayerWeb.AvatarComponents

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
      <.online_user
        :for={{dom_id, %{id: id, metas: [meta | _]}} <- @streams.presences}
        id={dom_id}
        player={id}
        colour={meta.colour}
        voice_chat_players={@voice_chat_players}
      />
    </ul>
    """
  end
end
