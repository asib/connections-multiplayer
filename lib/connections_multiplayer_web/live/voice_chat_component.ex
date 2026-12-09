defmodule ConnectionsMultiplayerWeb.VoiceChatComponent do
  @moduledoc """
  The voice chat controls on a game's page, and the signaling between the
  browser and the player's `ConnectionsMultiplayerWeb.VoiceChat.Peer`.

  This is a component of the game's LiveView rather than a LiveView nested in
  it, because LiveView destroys nested LiveViews, hooks and all, whenever the
  socket reconnects. A component's hook survives a reconnect, so the browser
  can rejoin voice chat on its own.

  The player's peer runs in, and sends its messages to, the LiveView's
  process. `attach_hook/1` passes them on to this component, so the LiveView
  has to call it in `mount/3`.

  The `VoiceChat` hook in `assets/js/voice_chat.js` drives the browser's side.
  Every time the browser joins, it picks a new session id and sends it with
  each event. The component tags what it pushes with the same id. Each side
  drops messages for any other session, which can still be on their way after
  the browser leaves and joins again.
  """

  use ConnectionsMultiplayerWeb, :live_component

  alias ConnectionsMultiplayerWeb.VoiceChat.Peer

  require Logger

  @id "voice-chat"

  @doc """
  Renders the voice chat for the game `game_id`.
  """
  attr :game_id, :string, required: true

  attr :player, :string,
    required: true,
    doc: "the player's avatar id, which LiveView only assigns once connected"

  def voice_chat(assigns) do
    assigns = assign(assigns, :id, @id)

    ~H"""
    <.live_component module={__MODULE__} id={@id} game_id={@game_id} player={@player} />
    """
  end

  @doc """
  Passes the voice chat's messages, which arrive at the LiveView's process, on
  to the component, and lets every other message through to the LiveView.
  """
  @spec attach_hook(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach_hook(socket) do
    Phoenix.LiveView.attach_hook(socket, :voice_chat, :handle_info, &forward_message/2)
  end

  defp forward_message({:voice_chat, _peer, _message} = message, socket) do
    send_update(__MODULE__, id: @id, message: message)
    {:halt, socket}
  end

  defp forward_message({:voice_chat_peer_down, _ref, :process, _peer, _reason} = message, socket) do
    send_update(__MODULE__, id: @id, message: message)
    {:halt, socket}
  end

  defp forward_message(_message, socket), do: {:cont, socket}

  @impl true
  def mount(socket) do
    {:ok, assign(socket, peer: nil, session: nil, status: :idle, muted?: false, error: nil)}
  end

  @impl true
  def update(%{message: message}, socket) do
    {:ok, handle_message(message, socket)}
  end

  def update(assigns, socket) do
    {:ok, assign(socket, game_id: assigns.game_id, player: assigns.player)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="voice-chat" phx-hook="VoiceChat" class="flex flex-col items-end gap-2">
      <div class="flex items-center gap-2">
        <p :if={@error} class="text-sm text-red-700" role="alert">{@error}</p>
        <p :if={@status == :connecting} class="text-sm text-gray-500" role="status">
          Connecting…
        </p>
        <button
          :if={@status != :idle}
          type="button"
          data-voice-chat-action="mute"
          aria-pressed={to_string(@muted?)}
          aria-label="Mute microphone"
          class={[
            "rounded-full p-4 w-fit inline-flex gap-2 items-center sm:block",
            if(@muted?,
              do: "bg-red-800 sm:hover:bg-red-800/90 text-white",
              else: "bg-gray-200 sm:hover:bg-gray-200/80 text-black"
            )
          ]}
        >
          <span class="sm:hidden">{if @muted?, do: "Unmute", else: "Mute"}</span>
          <svg
            xmlns="http://www.w3.org/2000/svg"
            fill="none"
            viewBox="0 0 24 24"
            stroke-width="1.5"
            stroke="currentColor"
            class="size-6"
            aria-hidden="true"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              d="M12 18.75a6 6 0 0 0 6-6v-1.5m-6 7.5a6 6 0 0 1-6-6v-1.5m6 7.5v3.75m-3.75 0h7.5M12 15.75a3 3 0 0 1-3-3V4.5a3 3 0 1 1 6 0v8.25a3 3 0 0 1-3 3Z"
            />
            <path :if={@muted?} stroke-linecap="round" d="M3 3l18 18" />
          </svg>
        </button>
        <button
          type="button"
          data-voice-chat-action={if @status == :idle, do: "join", else: "leave"}
          class={[
            "rounded-full p-4 w-fit text-white inline-flex gap-2 items-center sm:block",
            if(@status == :idle,
              do: "bg-blue-600 sm:hover:bg-blue-600/90",
              else: "bg-red-600 sm:hover:bg-red-600/90"
            )
          ]}
          aria-label={if @status == :idle, do: "Join voice chat", else: "Leave voice chat"}
        >
          <span class="sm:hidden">
            {if @status == :idle, do: "Join voice chat", else: "Leave voice chat"}
          </span>
          <svg
            xmlns="http://www.w3.org/2000/svg"
            fill="none"
            viewBox="0 0 24 24"
            stroke-width="1.5"
            stroke="currentColor"
            class={["size-6", @status != :idle && "rotate-[135deg] translate-y-[2px]"]}
            aria-hidden="true"
          >
            <path
              stroke-linecap="round"
              stroke-linejoin="round"
              d="M2.25 6.75c0 8.284 6.716 15 15 15h2.25a2.25 2.25 0 0 0 2.25-2.25v-1.372c0-.516-.351-.966-.852-1.091l-4.423-1.106c-.44-.11-.902.055-1.173.417l-.97 1.293c-.282.376-.769.542-1.21.38a12.035 12.035 0 0 1-7.143-7.143c-.162-.441.004-.928.38-1.21l1.293-.97c.363-.271.527-.734.417-1.173L6.963 3.102a1.125 1.125 0 0 0-1.091-.852H4.5A2.25 2.25 0 0 0 2.25 4.5v2.25Z"
            />
          </svg>
        </button>
      </div>
      <%!-- The hook adds an audio element here for every other player. LiveView
      must leave them alone, or a re-render would remove them. --%>
      <div id="voice-chat-audio" phx-update="ignore" class="hidden"></div>
    </div>
    """
  end

  @impl true
  def handle_event("join", %{"session" => session} = params, socket) when is_binary(session) do
    # The browser keeps its microphone, muted or not, when it reconnects, and
    # says which, because the LiveView may have restarted in the meantime.
    socket = socket |> stop_peer() |> assign(:muted?, params["muted"] == true)

    case Peer.start(socket.assigns.game_id, socket.assigns.player) do
      {:ok, peer} ->
        # The tag tells this monitor's message apart from the LiveView's own.
        :erlang.monitor(:process, peer, tag: :voice_chat_peer_down)

        {:noreply, assign(socket, peer: peer, session: session, status: :connecting, error: nil)}

      {:error, reason} ->
        Logger.error("Voice chat: could not start peer: #{inspect(reason)}")
        {:noreply, push_ended(socket, session, "error")}
    end
  end

  def handle_event("answer", %{"session" => session, "answer" => answer}, socket) do
    with %{peer: peer, session: ^session} when peer != nil <- socket.assigns,
         {:error, reason} <- Peer.apply_answer(peer, answer) do
      # A bad answer leaves the browser and the server disagreeing about the
      # connection, so start again.
      Logger.warning("Voice chat: could not apply answer: #{inspect(reason)}")
      {:noreply, socket |> stop_peer() |> push_ended(session, "error")}
    else
      _ok_or_stale -> {:noreply, socket}
    end
  end

  def handle_event("ice", %{"session" => session, "candidate" => candidate}, socket) do
    with %{peer: peer, session: ^session} when peer != nil <- socket.assigns do
      Peer.add_ice_candidate(peer, candidate)
    end

    {:noreply, socket}
  end

  def handle_event("leave", _params, socket) do
    {:noreply, socket |> stop_peer() |> assign(status: :idle, muted?: false)}
  end

  def handle_event("mute", %{"muted" => muted?}, socket) when is_boolean(muted?) do
    {:noreply, assign(socket, :muted?, muted?)}
  end

  def handle_event("error", %{"reason" => reason}, socket) do
    {:noreply, assign(socket, :error, error_message(reason))}
  end

  defp handle_message({:voice_chat, peer, message}, %{assigns: %{peer: peer}} = socket) do
    handle_peer_message(message, socket)
  end

  defp handle_message(
         {:voice_chat_peer_down, _ref, :process, peer, reason},
         %{assigns: %{peer: peer}} = socket
       ) do
    reason =
      case reason do
        {:shutdown, :connection_failed} -> "connection_failed"
        {:shutdown, :no_free_port} -> "full"
        _other -> "error"
      end

    session = socket.assigns.session
    socket |> assign(peer: nil, session: nil) |> push_ended(session, reason)
  end

  # Messages from a peer the player has since left.
  defp handle_message(_message, socket), do: socket

  defp handle_peer_message({:offer, offer}, socket) do
    push_event(socket, "voice-chat:offer", %{session: socket.assigns.session, offer: offer})
  end

  defp handle_peer_message({:ice_candidate, candidate}, socket) do
    push_event(socket, "voice-chat:ice", %{session: socket.assigns.session, candidate: candidate})
  end

  defp handle_peer_message({:connection_state, :connected}, socket) do
    assign(socket, status: :connected, error: nil)
  end

  defp handle_peer_message({:connection_state, _state}, socket), do: socket

  defp stop_peer(%{assigns: %{peer: nil}} = socket), do: socket

  defp stop_peer(%{assigns: %{peer: peer}} = socket) do
    Peer.leave(peer)
    assign(socket, peer: nil, session: nil)
  end

  # Tells the browser the server has dropped its side of the session, so the
  # browser can connect again or give up.
  defp push_ended(socket, session, reason) do
    socket
    |> assign(status: :connecting)
    |> push_event("voice-chat:ended", %{session: session, reason: reason})
  end

  defp error_message("microphone"), do: "Couldn't use your microphone."
  defp error_message("unsupported"), do: "Your browser doesn't support voice chat."
  defp error_message("full"), do: "Voice chat is full right now."
  defp error_message(_reason), do: "Couldn't connect to voice chat."
end
