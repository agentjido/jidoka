defmodule JidokaWeb.Router do
  @moduledoc false

  use JidokaWeb, :router
  import JidokaWeb.RouteDefinitions, only: [jidoka_routes: 2]

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {JidokaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  jidoka_routes("/", standalone: true)

  # Mount the admin spike and the development tools only when dev routes are enabled.
  if Application.compile_env(:jidoka, :dev_routes) do
    require JidokaAdmin.Routes

    JidokaAdmin.Routes.admin_routes("/admin",
      auth: :standalone_development,
      studio: Code.ensure_loaded?(JidoStudio.Router)
    )

    JidokaAdmin.Routes.studio_routes()

    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev", JidokaWeb do
      pipe_through :browser

      live_session :chat_component_preview,
                   JidokaWeb.RouteDefinitions.live_session_opts(
                     {JidokaWeb.LiveUserAuth, :live_optional_user}
                   ) do
        live "/chat-components", ChatPreviewLive, :index
      end
    end

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: JidokaWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
