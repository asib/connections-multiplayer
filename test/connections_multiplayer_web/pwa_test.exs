defmodule ConnectionsMultiplayerWeb.PwaTest do
  use ConnectionsMultiplayerWeb.ConnCase, async: true

  test "pages link the manifest and icons that installing the app needs", %{conn: conn} do
    page = conn |> get(~p"/") |> html_response(200) |> Floki.parse_document!()

    [manifest_path] = Floki.attribute(page, ~s(link[rel="manifest"]), "href")
    manifest = conn |> get(manifest_path) |> response(200) |> Jason.decode!()

    sizes =
      for %{"src" => src, "sizes" => sizes} <- manifest["icons"] do
        assert png_size(conn, src) == sizes, "#{src} isn't the size the manifest gives"
        sizes
      end

    # Chrome won't offer to install the app without both of these sizes.
    assert "192x192" in sizes
    assert "512x512" in sizes

    [touch_icon_path] = Floki.attribute(page, ~s(link[rel="apple-touch-icon"]), "href")
    # The size iPhones use for home screen icons.
    assert png_size(conn, touch_icon_path) == "180x180"
  end

  test "the service worker is served from the root, so that it controls every page",
       %{conn: conn} do
    conn = get(conn, "/sw.js")

    assert response(conn, 200)
    # Browsers refuse to register a service worker served as anything else.
    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "javascript"
  end

  defp png_size(conn, path) do
    <<0x89, "PNG\r\n", 0x1A, "\n", _length::32, "IHDR", width::32, height::32, _rest::binary>> =
      conn |> get(path) |> response(200)

    "#{width}x#{height}"
  end
end
