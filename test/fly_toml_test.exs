defmodule ConnectionsMultiplayer.FlyTomlTest do
  # Fly.io only routes UDP to the ports fly.toml declares as UDP services, and
  # voice chat only listens on the ports VOICE_CHAT_UDP_PORTS names (see
  # config/runtime.exs). A player given a port outside the declared ones
  # can't be reached through the app's dedicated IPv4 address.
  use ExUnit.Case, async: true

  for file <- ["fly.toml", "staging.fly.toml"] do
    test "#{file} declares every UDP port voice chat listens on" do
      toml = File.read!(unquote(file))

      env =
        Regex.run(~r/^\s*VOICE_CHAT_UDP_PORTS = ['"](\d+)-(\d+)['"]/m, toml,
          capture: :all_but_first
        )

      assert match?([_first, _last], env), "expected VOICE_CHAT_UDP_PORTS = 'first-last' in [env]"
      [first, last] = env

      listened = MapSet.new(String.to_integer(first)..String.to_integer(last))
      declared = MapSet.new(udp_ports(toml))

      assert MapSet.subset?(listened, declared),
             "not declared: #{inspect(listened |> MapSet.difference(declared) |> Enum.sort())}"
    end
  end

  # The ports of every [[services]] table with protocol 'udp', up to the next
  # top-level table that isn't one of the service's own.
  defp udp_ports(toml) do
    toml
    |> String.split(~r/^\[\[services\]\]$/m)
    |> Enum.drop(1)
    |> Enum.map(&(&1 |> String.split(~r/^\[(?!\[?services\.)/m) |> hd()))
    |> Enum.filter(&(&1 =~ ~r/^\s*protocol = ['"]udp['"]$/m))
    |> Enum.flat_map(&Regex.scan(~r/^\s*port = (\d+)$/m, &1, capture: :all_but_first))
    |> Enum.map(fn [port] -> String.to_integer(port) end)
  end
end
