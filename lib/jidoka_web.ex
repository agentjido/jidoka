defmodule JidokaWeb do
  use Boundary,
    top_level?: true,
    deps: [JidokaLink, JidokaAdmin],
    check: [in: true, out: true, aliases: true],
    exports: [Endpoint, HostAuth, Routes, StaticAssets, Layouts]

  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use JidokaWeb, :controller
      use JidokaWeb, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  @doc "Lists the paths served by the Jidoka static plug."
  def static_paths, do: ~w(assets fonts images favicon.ico robots.txt)

  @doc false
  defdelegate path(context, path), to: JidokaWeb.Routes

  @doc "Sets up a Jidoka Phoenix router."
  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
      alias JidokaLink, as: Link
    end
  end

  @doc "Sets up a Jidoka Phoenix channel."
  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  @doc "Sets up a Jidoka Phoenix controller."
  def controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]

      use Gettext, backend: JidokaWeb.Gettext

      import Plug.Conn
      alias JidokaLink, as: Link

      unquote(verified_routes())
    end
  end

  @doc "Sets up a Jidoka LiveView."
  def live_view do
    quote do
      use Phoenix.LiveView

      unquote(html_helpers())
    end
  end

  @doc "Sets up a Jidoka LiveComponent."
  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  @doc "Sets up a Jidoka HTML module."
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
      use Gettext, backend: JidokaWeb.Gettext

      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components
      import JidokaWeb.CoreComponents

      # Common modules used in templates
      alias Phoenix.LiveView.JS
      alias JidokaLink, as: Link
      alias JidokaWeb.Layouts

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  @doc "Sets up route verification for Jidoka."
  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: JidokaWeb.Routes,
        router: JidokaWeb.Router,
        statics: JidokaWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
