# A voice chat peer makes its first offer only after generating a DTLS key
# and certificate, which can take longer than ExUnit's default 100ms while
# other tests run alongside.
ExUnit.start(assert_receive_timeout: 1_000)
Ecto.Adapters.SQL.Sandbox.mode(ConnectionsMultiplayer.Repo, :manual)
