defmodule ConnectionsMultiplayerWeb.AvatarComponentsTest do
  use ExUnit.Case, async: true

  alias ConnectionsMultiplayerWeb.AvatarComponents

  test "names the animal in an avatar id, even in an id of another form" do
    assert AvatarComponents.avatar_name("Duck-1234") == "Duck"
    assert AvatarComponents.avatar_name("Duck") == "Duck"
    assert AvatarComponents.avatar_name("Duck-12-34") == "Duck"
  end
end
