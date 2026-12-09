defmodule ConnectionsMultiplayerWeb do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use ConnectionsMultiplayerWeb, :controller
      use ConnectionsMultiplayerWeb, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  # Every file at the top level of priv/static must be listed here, or the
  # router's "/:game_id" route treats its name as a game. Link to those files
  # by their plain path, not with ~p: in production, ~p links the copy that
  # phx.digest makes, such as "/sw-<digest>.js", and only the plain name is
  # listed here. Files in a directory, such as "/images/logo.svg", can use ~p.
  def static_paths,
    do: ~w(assets fonts images avatars favicon.ico robots.txt manifest.webmanifest sw.js)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller,
        formats: [:html, :json],
        layouts: [html: ConnectionsMultiplayerWeb.Layouts]

      use Gettext, backend: ConnectionsMultiplayerWeb.Gettext

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView,
        layout: {ConnectionsMultiplayerWeb.Layouts, :app}

      unquote(html_helpers())
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # Translation
      use Gettext, backend: ConnectionsMultiplayerWeb.Gettext

      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components
      import ConnectionsMultiplayerWeb.CoreComponents

      # Shortcut for generating JS commands
      alias Phoenix.LiveView.JS

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: ConnectionsMultiplayerWeb.Endpoint,
        router: ConnectionsMultiplayerWeb.Router,
        statics: ConnectionsMultiplayerWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
