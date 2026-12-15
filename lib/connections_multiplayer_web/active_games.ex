defmodule ConnectionsMultiplayerWeb.ActiveGames do
  @moduledoc """
  Keeps the list of games that have players online right now, for the home
  page.

  `ConnectionsMultiplayerWeb.Presence` reports every change to a game's
  online players with `update/2`. `list/0` returns the games, and a process
  that calls `subscribe/0` gets the whole list again, as
  `{ConnectionsMultiplayerWeb.ActiveGames, games}`, whenever the list changes.

  ActiveGames only hears about changes, so the list is right only while
  ActiveGames and Presence both keep running. After ActiveGames restarts,
  games are missing from the list until their players next change. After
  Presence restarts, games stay listed after their players have gone, until
  someone joins them again. Neither
  process should crash in normal running.
  """

  use GenServer

  alias Phoenix.PubSub

  @topic "active_games"

  @typedoc "A player online in a game, with the Tailwind class of the player's colour."
  @type player :: %{id: String.t(), colour: String.t()}

  @typedoc "A game with players online, in order of the players' ids."
  @type game :: %{id: String.t(), players: [player, ...]}

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  end

  @doc """
  Returns the games with players online, in the order their first players
  arrived. A new game goes at the end, so games keep their places as others
  come and go. A game whose players all leave starts again at the end.
  """
  @spec list() :: [game]
  def list do
    GenServer.call(__MODULE__, :list)
  end

  @doc """
  Sends the calling process `{ConnectionsMultiplayerWeb.ActiveGames, games}`,
  with the same games as `list/0`, whenever the games change.
  """
  @spec subscribe() :: :ok | {:error, term}
  def subscribe do
    PubSub.subscribe(ConnectionsMultiplayer.PubSub, @topic)
  end

  @doc """
  Records the players online in the game `game_id`. A game leaves the list
  once no players are left.
  """
  @spec update(String.t(), [player]) :: :ok
  def update(game_id, players) do
    GenServer.cast(__MODULE__, {:update, game_id, players})
  end

  @impl true
  def init(nil) do
    # :games maps each game's id to {arrival, game}, where arrival counts up
    # from 0 in the order the games' first players arrived.
    {:ok, %{games: %{}, next_arrival: 0}}
  end

  @impl true
  def handle_call(:list, _from, state) do
    {:reply, games(state), state}
  end

  @impl true
  def handle_cast({:update, game_id, players}, state) do
    new_state = put_players(state, game_id, Enum.sort_by(players, & &1.id))

    # Each node's ActiveGames hears its own Presence's diffs and answers its
    # own node's list/0 calls, so it tells only its own node's subscribers.
    if new_state != state do
      PubSub.local_broadcast(
        ConnectionsMultiplayer.PubSub,
        @topic,
        {__MODULE__, games(new_state)}
      )
    end

    {:noreply, new_state}
  end

  defp put_players(state, game_id, []) do
    %{state | games: Map.delete(state.games, game_id)}
  end

  defp put_players(state, game_id, players) do
    game = %{id: game_id, players: players}

    case state.games do
      %{^game_id => {arrival, _game}} ->
        %{state | games: Map.put(state.games, game_id, {arrival, game})}

      _games ->
        %{
          state
          | games: Map.put(state.games, game_id, {state.next_arrival, game}),
            next_arrival: state.next_arrival + 1
        }
    end
  end

  defp games(state) do
    state.games
    |> Map.values()
    |> Enum.sort_by(fn {arrival, _game} -> arrival end)
    |> Enum.map(fn {_arrival, game} -> game end)
  end
end
