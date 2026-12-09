defmodule ConnectionsMultiplayerWeb.Eventually do
  @moduledoc """
  Waits, in tests, for something that another process makes true.
  """

  import ExUnit.Assertions

  @doc """
  Calls `fun` every 20 ms until `fun` returns a truthy value, and fails the
  test if that hasn't happened within `timeout` milliseconds.
  """
  def assert_eventually(fun, timeout \\ 5_000) do
    poll(fun, System.monotonic_time(:millisecond) + timeout)
  end

  defp poll(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) < deadline ->
        Process.sleep(20)
        poll(fun, deadline)

      true ->
        flunk("the condition didn't hold in time")
    end
  end
end
