import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/connections_multiplayer start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :connections_multiplayer, ConnectionsMultiplayerWeb.Endpoint, server: true
end

if config_env() == :prod and System.get_env("FLY_APP_NAME") do
  # On Fly.io, UDP only reaches a machine through the app's dedicated IPv4
  # address (see the README), on the ports fly.toml declares as UDP services,
  # at the address fly-global-services resolves to. So voice chat must only
  # offer that address, and only those ports, which VOICE_CHAT_UDP_PORTS in
  # fly.toml names as "first-last". Each player in voice chat takes one port.
  udp_ports = System.fetch_env!("VOICE_CHAT_UDP_PORTS")

  ice_port_range =
    with [first, last] <- Regex.run(~r/\A(\d+)-(\d+)\z/, udp_ports, capture: :all_but_first),
         {first, last} = {String.to_integer(first), String.to_integer(last)},
         true <- 1024 <= first and first <= last and last <= 65535 do
      first..last
    else
      _invalid ->
        raise """
        VOICE_CHAT_UDP_PORTS should name the voice chat's UDP ports as \
        "first-last", between 1024 and 65535, such as "50000-50019", \
        but it is #{inspect(udp_ports)}\
        """
    end

  config :connections_multiplayer, :voice_chat,
    ice_ip_filter: &ExWebRTC.ICE.FlyIpFilter.ip_filter/1,
    ice_port_range: ice_port_range
end

if config_env() == :prod do
  database_path =
    System.get_env("DATABASE_PATH") ||
      raise """
      environment variable DATABASE_PATH is missing.
      For example: /etc/connections_multiplayer/connections_multiplayer.db
      """

  config :connections_multiplayer, ConnectionsMultiplayer.Repo,
    database: database_path,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "5")

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :connections_multiplayer, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :connections_multiplayer, ConnectionsMultiplayerWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :connections_multiplayer, ConnectionsMultiplayerWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :connections_multiplayer, ConnectionsMultiplayerWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end
