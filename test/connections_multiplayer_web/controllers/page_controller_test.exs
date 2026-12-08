defmodule ConnectionsMultiplayerWeb.PageControllerTest do
  use ConnectionsMultiplayerWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Connections Multiplayer"
  end
end
