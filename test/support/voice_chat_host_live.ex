defmodule ConnectionsMultiplayerWeb.VoiceChatHostLive do
  @moduledoc """
  Hosts `ConnectionsMultiplayerWeb.VoiceChatComponent` in tests the way
  `PlayLive` does, without a game to load.

  It sends the test process (the `"test"` pid in its session) every message
  that reaches its own `handle_info/2`.
  """

  use ConnectionsMultiplayerWeb, :live_view

  alias ConnectionsMultiplayerWeb.VoiceChatComponent

  @impl true
  def mount(_params, %{"game_id" => game_id, "player" => player, "test" => test}, socket) do
    socket =
      socket
      |> assign(game_id: game_id, player: player, test: test)
      |> VoiceChatComponent.attach_hook()

    {:ok, socket, layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <VoiceChatComponent.voice_chat game_id={@game_id} player={@player} />
    """
  end

  @impl true
  def handle_info(message, socket) do
    send(socket.assigns.test, {:host_received, message})
    {:noreply, socket}
  end
end
