defmodule ConnectionsMultiplayerWeb.Layouts do
  @moduledoc """
  This module holds different layouts used by your application.

  See the `layouts` directory for all templates available.
  The "root" layout is a skeleton rendered as part of the
  application router. The "app" layout is set as the default
  layout on both `use ConnectionsMultiplayerWeb, :controller` and
  `use ConnectionsMultiplayerWeb, :live_view`.
  """
  use ConnectionsMultiplayerWeb, :html

  embed_templates "layouts/*"

  @service_worker? Application.compile_env(:connections_multiplayer, :service_worker, false)

  # Whether the root layout names the service worker for app.js to register.
  defp service_worker?, do: @service_worker?
end
