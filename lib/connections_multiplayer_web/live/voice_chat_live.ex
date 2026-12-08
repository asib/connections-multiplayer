defmodule ConnectionsMultiplayerWeb.VoiceChatLive do
  @moduledoc """
  The voice chat controls on a game's page, and the signaling between the
  browser and the player's `ConnectionsMultiplayerWeb.VoiceChat.Peer`.

  `PlayLive` renders this LiveView nested inside itself, so the stream of
  signaling messages doesn't re-render the game.

  The `VoiceChat` hook in `assets/js/voice_chat.js` drives the browser's side.
  Every time the browser joins, it picks a new session id and sends it with
  each event. The LiveView tags what it pushes with the same id. Each side
  drops messages for any other session, which can still be on their way after
  the browser leaves and joins again.
  """

  use ConnectionsMultiplayerWeb, :live_view

  alias ConnectionsMultiplayerWeb.VoiceChat.Peer

  require Logger

  @impl true
  def mount(_params, %{"game_id" => game_id}, socket) do
    socket =
      assign(socket,
        game_id: game_id,
        peer: nil,
        session: nil,
        status: :idle,
        muted?: false,
        error: nil
      )

    {:ok, socket, layout: false}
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
  def handle_event("join", %{"session" => session}, socket) when is_binary(session) do
    socket = stop_peer(socket)

    case Peer.start(socket.assigns.game_id) do
      {:ok, peer} ->
        Process.monitor(peer)

        # The browser keeps its microphone, muted or not, when it reconnects,
        # so leave `muted?` as it is.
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

  @impl true
  def handle_info({:voice_chat, peer, message}, %{assigns: %{peer: peer}} = socket) do
    {:noreply, handle_peer_message(message, socket)}
  end

  # Messages from a peer the player has since left.
  def handle_info({:voice_chat, _old_peer, _message}, socket), do: {:noreply, socket}

  def handle_info({:DOWN, _ref, :process, peer, reason}, %{assigns: %{peer: peer}} = socket) do
    reason =
      case reason do
        {:shutdown, :connection_failed} -> "connection_failed"
        _other -> "error"
      end

    session = socket.assigns.session
    {:noreply, socket |> assign(peer: nil, session: nil) |> push_ended(session, reason)}
  end

  def handle_info({:DOWN, _ref, :process, _old_peer, _reason}, socket), do: {:noreply, socket}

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
  defp error_message(_reason), do: "Couldn't connect to voice chat."
end
