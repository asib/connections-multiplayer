defmodule ConnectionsMultiplayerWeb.GameChannel do
  use ConnectionsMultiplayerWeb, :channel

  alias ConnectionsMultiplayerWeb.Hooks.InitAssigns
  alias ConnectionsMultiplayerWeb.Presence

  # Browsers send their own avatar and colour, so the channel only accepts
  # the ones the server gives out. Every page that shows the player renders
  # them, and the home page shows every game's players to every visitor.
  @impl true
  def join("game:" <> _game_id, %{"avatar" => avatar, "colour" => colour}, socket) do
    if InitAssigns.avatar?(avatar) and InitAssigns.colour?(colour) do
      socket =
        socket
        |> assign(:avatar, avatar)
        |> assign(:colour, colour)

      send(self(), :after_join)
      {:ok, socket}
    else
      {:error, %{reason: "invalid avatar or colour"}}
    end
  end

  @impl true
  def handle_info(:after_join, socket) do
    {:ok, _} =
      Presence.track(
        socket,
        socket.assigns.avatar,
        %{
          id: socket.assigns.avatar,
          colour: socket.assigns.colour
        }
      )

    {:noreply, socket}
  end
end
