defmodule ConnectionsMultiplayerWeb.LobbyLive do
  use ConnectionsMultiplayerWeb, :live_view

  import ConnectionsMultiplayerWeb.AvatarComponents, only: [small_avatar: 1]

  alias ConnectionsMultiplayerWeb.ActiveGames

  # How many of a game's players the list shows avatars for. The list says
  # how many players there are in words too.
  @avatars_shown 4

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      ActiveGames.subscribe()
    end

    {:ok, assign(socket, :games, ActiveGames.list())}
  end

  @impl true
  def handle_event("new-game", _params, socket) do
    {:noreply, push_navigate(socket, to: ~p"/#{random_game_id()}")}
  end

  @impl true
  def handle_info({ActiveGames, games}, socket) do
    {:noreply, assign(socket, :games, games)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col items-center justify-center h-full w-full">
      <%!-- With games to list, the title's row shrinks to the title, and the
      list gets the rest of the card, at least 8rem of it. The card grows
      beyond its usual height, and the page scrolls, only on screens too
      short for that. --%>
      <div class={[
        "grid justify-items-center min-h-[calc(100%-26vh)] lg:min-h-[calc(100%-34vh)] w-[calc(100%-2rem)] rounded-lg bg-[rgb(179,167,254)] p-4",
        if(@games == [],
          do: "grid-rows-[1fr,min-content,1fr]",
          else: "grid-rows-[auto,min-content,minmax(8rem,1fr)]"
        )
      ]}>
        <h1 class="text-2xl md:text-3xl font-[Charter] text-center pb-8 self-end">
          Connections Multiplayer
        </h1>

        <div class="flex flex-col justify-center items-center">
          <button
            class="bg-black text-white rounded-full py-2 px-4 sm:py-4 sm:px-6 text-center"
            phx-click="new-game"
          >
            New Game
          </button>
          <.games_summary games={@games} />
        </div>

        <%!-- The list is positioned absolutely, so that its length doesn't
        count towards the card's height. A long list scrolls within the
        card's last row instead of making the card, and the page, taller. --%>
        <div :if={@games != []} class="relative mt-6 w-full max-w-md">
          <ul
            aria-label="Games being played"
            class="absolute inset-x-0 top-0 max-h-full overflow-y-auto space-y-2"
          >
            <%!-- The ids tie each item to its game, so that LiveView patches
            items by game rather than by position, and the link with keyboard
            focus keeps pointing at the same game as the list changes. --%>
            <li :for={game <- @games} id={"active-game-#{game.id}"}>
              <.link
                navigate={~p"/#{game.id}"}
                class="flex flex-col gap-2 rounded-lg bg-white/60 px-4 py-3 hover:bg-white/90 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-black sm:flex-row sm:items-center sm:justify-between sm:gap-4"
              >
                <span class="min-w-0 font-bold [overflow-wrap:anywhere]">{game.id}</span>
                <span class="flex shrink-0 items-center gap-2">
                  <span class="flex -space-x-2">
                    <.small_avatar
                      :for={player <- shown_players(game.players)}
                      player={player.id}
                      colour={player.colour}
                      class="size-7 ring-2 ring-white"
                    />
                  </span>
                  <span class="text-sm">
                    {length(game.players)} {plural(length(game.players), "player", "players")}
                  </span>
                </span>
              </.link>
            </li>
          </ul>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Renders how many games are being played, and how many players are online
  in them. A player in several games counts once.
  """
  attr :games, :list, required: true, doc: "the games, as `ActiveGames.list/0` returns them"

  def games_summary(assigns) do
    assigns =
      assign(assigns,
        games_count: length(assigns.games),
        players_count:
          assigns.games |> Enum.flat_map(& &1.players) |> Enum.uniq_by(& &1.id) |> length()
      )

    ~H"""
    <p class="pt-4 text-center">
      <span class="font-bold">{@games_count}</span>
      {plural(@games_count, "game is", "games are")} currently being played with
      <span class="font-bold">{@players_count}</span>
      {plural(@players_count, "player", "players")} online.
    </p>
    """
  end

  defp shown_players(players), do: Enum.take(players, @avatars_shown)

  defp plural(1, one, _many), do: one
  defp plural(_count, _one, many), do: many

  defp random_game_id() do
    MnemonicSlugs.generate_slug(3)
  end
end
