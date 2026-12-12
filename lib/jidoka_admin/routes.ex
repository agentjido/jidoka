defmodule JidokaAdmin.Routes do
  @moduledoc "Mounts Jidoka Admin with the Phoenix host's browser pipeline and LiveView socket."

  @doc """
  Mounts Admin at a path. Supply an adapter that implements
  `JidokaAdmin.Auth` and use the host pipeline that fetches the session.
  The `:socket_path` option defaults to `"/live"`.
  """
  defmacro admin_routes(path, opts) do
    quote bind_quoted: [path: path, opts: opts] do
      import Phoenix.LiveView.Router

      auth = Keyword.fetch!(opts, :auth)
      studio? = Keyword.get(opts, :studio, false)
      browser = Keyword.get(opts, :browser, :browser)
      standalone? = auth == :standalone_development
      mount = Phoenix.Router.scoped_path(__MODULE__, path) |> String.trim_trailing("/")
      socket_path = Keyword.get(opts, :socket_path, "/live")

      pipeline :jidoka_admin_browser do
        plug :put_root_layout, html: {JidokaWeb.Layouts, :root}
        plug JidokaAdmin.Auth, auth
      end

      scope path,
        alias: false,
        private: %{
          jidoka_mount: mount,
          jidoka_socket_path: socket_path,
          jidoka_standalone: standalone?,
          jidoka_admin_studio: studio?
        } do
        unless standalone? do
          for directory <- ~w(assets fonts images) do
            forward "/" <> directory, JidokaWeb.StaticAssets, directory
          end
        end

        scope "/" do
          pipe_through [browser, :jidoka_admin_browser]

          post "/diagnostics/download", JidokaAdmin.DiagnosticDownload, :download

          live_session :jidoka_admin,
            session: {JidokaAdmin.Auth, :session, [auth]},
            on_mount: {JidokaAdmin.Auth, auth},
            root_layout: {JidokaWeb.Layouts, :root} do
            live "/", JidokaAdmin.AdminLive, :index
            live "/operator", JidokaAdmin.AdminLive, :operator
            live "/capabilities", JidokaAdmin.CapabilityLive, :capabilities
            live "/sessions", JidokaAdmin.DiagnosticsLive, :sessions
            live "/traces", JidokaAdmin.DiagnosticsLive, :traces
            live "/failures", JidokaAdmin.DiagnosticsLive, :failures
            live "/find", JidokaAdmin.DiagnosticsLive, :find
            live "/access", JidokaAdmin.DiagnosticsLive, :access
            live "/diagnostics", JidokaAdmin.DiagnosticsLive, :diagnostics
            live "/accounts", JidokaAdmin.ContextLive, :accounts
            live "/agents", JidokaAdmin.ContextLive, :agents
            live "/chat", JidokaAdmin.ContextLive, :chat
            live "/inference", JidokaAdmin.ContextLive, :inference
            live "/realm", JidokaAdmin.ContextLive, :realm
            live "/runtime", JidokaAdmin.ContextLive, :runtime
            live "/settings", JidokaAdmin.ContextLive, :settings
            live "/storage", JidokaAdmin.ContextLive, :storage
            live "/system", JidokaAdmin.ContextLive, :system
          end
        end
      end
    end
  end

  @doc false
  defmacro studio_routes do
    if Code.ensure_loaded?(JidoStudio.Router) do
      quote do
        import JidoStudio.Router, only: [jido_studio: 2]

        scope "/admin", alias: false do
          pipe_through :browser
          jido_studio("/studio", jido: unquote(Jidoka.Jido))
        end
      end
    end
  end

  @doc false
  def path(context, "/admin" <> suffix) do
    assigns = Map.get(context, :assigns, context)
    (assigns[:admin_prefix] || "/admin") <> suffix
  end

  def path(_context, path), do: path
end
