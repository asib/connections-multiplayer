defmodule ConnectionsMultiplayerWeb.PlayLiveTest do
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  # The browser joins the game's presence topic with this id, so the id must
  # match the one the server uses, even when the URL percent-encodes it.
  test "gives the browser the game's id, decoded from the URL", %{conn: conn} do
    html = conn |> get("/caf%C3%A9 au lait") |> html_response(200)

    assert html |> Floki.parse_document!() |> Floki.attribute("#game-id", "value") == [
             "café au lait"
           ]
  end
end
