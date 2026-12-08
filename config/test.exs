import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :connections_multiplayer, ConnectionsMultiplayer.Repo,
  database: Path.expand("../connections_multiplayer_test.db", __DIR__),
  pool_size: 5,
  pool: Ecto.Adapters.SQL.Sandbox

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :connections_multiplayer, ConnectionsMultiplayerWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "S43B7dRE4+StqQHyPgy4fbR0FRjnypMy1BaBF2nUDWty8UuftTTnOPZdmAWB49TT",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Voice chat tests connect real peer connections to each other on this
# machine, so they need no STUN server, and stick to IPv4 host addresses.
config :connections_multiplayer, :voice_chat,
  ice_servers: [],
  ice_ip_filter: &ConnectionsMultiplayerWeb.VoiceChatClient.ipv4?/1
