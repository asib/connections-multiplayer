defmodule ConnectionsMultiplayer.FlyTomlTest do
  # Fly.io only routes UDP to the ports fly.toml declares as UDP services, and
  # voice chat only listens on the ports VOICE_CHAT_UDP_PORTS names (see
  # config/runtime.exs). A player given a port outside the declared ones
  # can't be reached through the app's dedicated IPv4 address.
  use ExUnit.Case, async: true

  for file <- ["fly.toml", "staging.fly.toml"] do
    test "#{file} declares exactly the UDP ports voice chat listens on" do
      toml = File.read!(unquote(file))

      [first, last] =
        ~r/^\s*VOICE_CHAT_UDP_PORTS = ['"](\d+)-(\d+)['"]$/m
        |> Regex.run(toml, capture: :all_but_first)
        |> Enum.map(&String.to_integer/1)

      assert Enum.sort(udp_ports(toml)) == Enum.to_list(first..last)
    end
  end

  # The ports of every [[services]] table with protocol 'udp', up to the next
  # top-level table.
  defp udp_ports(toml) do
    toml
    |> String.split(~r/^\[\[services\]\]$/m)
    |> Enum.drop(1)
    |> Enum.map(&(&1 |> String.split(~r/^\[(?!\[services\.)/m) |> hd()))
    |> Enum.filter(&(&1 =~ ~r/^\s*protocol = ['"]udp['"]$/m))
    |> Enum.flat_map(&Regex.scan(~r/^\s*port = (\d+)$/m, &1, capture: :all_but_first))
    |> Enum.map(fn [port] -> String.to_integer(port) end)
  end
end
