defmodule ConnectionsMultiplayerWeb.VoiceChat do
  @moduledoc """
  Keeps track of who is in each game's voice chat, and passes audio between them.

  Each player in a voice chat is a `ConnectionsMultiplayerWeb.VoiceChat.Peer`.
  Peers register under their game in a `Registry`, which forgets them when they
  exit, and send each other messages on the game's `Phoenix.PubSub` topic:

    * `{:voice_chat_joined, peer}` when a peer joins.
    * `{:voice_chat_rtp, peer, packet}` for every audio packet a peer receives
      from its player's microphone.

  Peers watch each other with monitors to find out when one leaves.

  Once a player's connection is up, the player's peer also lists the player
  in the game's voice chat with `ConnectionsMultiplayerWeb.Presence`, along
  with whether the player is speaking. `players/1` reads that list, and
  `subscribe_players/1` tells a process when it changes. Presence drops a
  peer's entry when the peer exits, however it exits, so a player never stays
  listed, or speaking, after leaving.

  Like the games themselves, which live in `ConnectionsMultiplayerWeb.GameRegistry`,
  a voice chat lives on a single node, so all of this stays local to the node.
  """

  use Supervisor

  alias ConnectionsMultiplayerWeb.Presence
  alias Phoenix.PubSub

  @pubsub ConnectionsMultiplayer.PubSub

  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = [
      {Registry, keys: :duplicate, name: __MODULE__.Registry},
      {DynamicSupervisor, name: __MODULE__.PeerSupervisor, strategy: :one_for_one}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc """
  Adds the calling peer to the voice chat of `game_id`.

  Subscribes the caller to the game's topic, tells the peers already in the
  voice chat about it, and returns their pids.

  The caller subscribes and registers before it looks up the others. So when
  two peers join at the same time, each either finds the other in the registry
  or hears the other's `:voice_chat_joined` message, and may get both.
  """
  @spec join(String.t()) :: [pid()]
  def join(game_id) do
    :ok = PubSub.subscribe(@pubsub, topic(game_id))
    {:ok, _owner} = Registry.register(__MODULE__.Registry, game_id, nil)

    :ok =
      PubSub.local_broadcast_from(@pubsub, self(), topic(game_id), {:voice_chat_joined, self()})

    peers(game_id) -- [self()]
  end

  @doc """
  Returns the pids of the peers in the voice chat of `game_id`.
  """
  @spec peers(String.t()) :: [pid()]
  def peers(game_id) do
    for {pid, _value} <- Registry.lookup(__MODULE__.Registry, game_id), do: pid
  end

  @doc """
  Sends an audio packet from the calling peer to the other peers in its game.
  """
  @spec broadcast_rtp(String.t(), ExRTP.Packet.t()) :: :ok
  def broadcast_rtp(game_id, packet) do
    PubSub.local_broadcast_from(
      @pubsub,
      self(),
      topic(game_id),
      {:voice_chat_rtp, self(), packet}
    )
  end

  @doc """
  Lists `player`, the calling peer's player, in the voice chat of `game_id`,
  as not speaking.

  A peer lists its player once the player's connection is up, so that a
  player whose connection never comes up is never shown as in voice chat.
  """
  @spec list_player(String.t(), String.t()) :: :ok
  def list_player(game_id, player) do
    {:ok, _ref} =
      Presence.track(self(), players_topic(game_id), player, player_meta(player, false))

    :ok
  end

  @doc """
  Says whether the calling peer's player, in the voice chat of `game_id`, is
  speaking. The peer must have listed the player with `list_player/2`.
  """
  @spec set_speaking(String.t(), String.t(), boolean()) :: :ok
  def set_speaking(game_id, player, speaking?) do
    {:ok, _ref} =
      Presence.update(self(), players_topic(game_id), player, player_meta(player, speaking?))

    :ok
  end

  @doc """
  Returns the players in the voice chat of `game_id`, each with whether they
  are speaking.

  For a moment while a player's voice chat reconnects, the old and new peers
  can both list the player. The player is speaking when either peer says so.
  """
  @spec players(String.t()) :: %{String.t() => boolean()}
  def players(game_id) do
    for {player, %{metas: metas}} <- Presence.list(players_topic(game_id)), into: %{} do
      {player, Enum.any?(metas, & &1.speaking?)}
    end
  end

  @doc """
  Subscribes the caller to changes in `players(game_id)`.

  Each change arrives as a `%Phoenix.Socket.Broadcast{event: "presence_diff"}`
  message, whose `topic` is `players_topic(game_id)`.
  """
  @spec subscribe_players(String.t()) :: :ok | {:error, term()}
  def subscribe_players(game_id), do: PubSub.subscribe(@pubsub, players_topic(game_id))

  @doc """
  The topic of the presence list of players in the voice chat of `game_id`.
  """
  @spec players_topic(String.t()) :: String.t()
  def players_topic(game_id), do: "voice_chat_players:#{game_id}"

  @doc """
  Returns the options each peer starts its `ExWebRTC.PeerConnection` with.

  They come from the `:voice_chat` key of the `:connections_multiplayer`
  application environment. See `config/config.exs` and `config/runtime.exs`.
  """
  @spec peer_connection_options() :: Keyword.t()
  def peer_connection_options do
    :connections_multiplayer
    |> Application.get_env(:voice_chat, [])
    |> Keyword.take([:ice_servers, :ice_ip_filter, :ice_port_range])
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp topic(game_id), do: "voice_chat:#{game_id}"

  # ConnectionsMultiplayerWeb.Presence.fetch/2 needs each meta's id.
  defp player_meta(player, speaking?), do: %{id: player, speaking?: speaking?}
end
