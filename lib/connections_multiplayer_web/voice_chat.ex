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

  Like the games themselves, which live in `ConnectionsMultiplayerWeb.GameRegistry`,
  a voice chat lives on a single node, so all of this stays local to the node.
  """

  use Supervisor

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
end
