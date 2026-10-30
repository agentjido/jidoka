defmodule JidokaWeb.Router do
  use JidokaWeb, :router
  use AshAuthentication.Phoenix.Router

  @auth_routes_prefix Jidoka.Authentication.auth_routes_prefix()
  @sign_in_path Jidoka.Authentication.sign_in_path()
  @sign_out_path Jidoka.Authentication.sign_out_path()
  @authentication_profile Application.compile_env!(:jidoka, :authentication).profile
  @register_route if(@authentication_profile == :hosted,
                    do: Jidoka.Authentication.register_path()
                  )

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {JidokaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :load_from_session
    plug JidokaWeb.Plugs.RegistrationGate
  end

  pipeline :setup_incomplete do
    plug JidokaWeb.Plugs.OnboardingGate, surface: :onboarding
  end

  pipeline :setup_complete do
    plug JidokaWeb.Plugs.OnboardingGate, surface: :protected
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :mcp_api do
    plug JidokaMCP.Plug.BearerAuth
  end

  scope "/", JidokaWeb do
    pipe_through :browser

    post "/auth/local-device/claim", LocalDeviceController, :claim
    post "/auth/local-device/sign-in", LocalDeviceController, :sign_in

    auth_routes AuthController, Jidoka.Accounts.User, path: @auth_routes_prefix
    sign_out_route AuthController, @sign_out_path, overrides: [JidokaWeb.AuthOverrides]

    sign_in_route(
      path: @sign_in_path,
      live_view: JidokaWeb.SignInLive,
      register_path: @register_route,
      auth_routes_prefix: @auth_routes_prefix,
      overrides: [JidokaWeb.AuthOverrides],
      on_mount: [{JidokaWeb.LiveUserAuth, :live_no_user}]
    )
  end

  scope "/", JidokaWeb do
    pipe_through [:browser, :setup_incomplete]

    get "/onboarding", PageController, :legacy_onboarding

    ash_authentication_live_session :onboarding,
      on_mount: {JidokaWeb.LiveUserAuth, :live_optional_user} do
      live "/", OnboardingLive, :index
    end
  end

  scope "/", JidokaWeb do
    pipe_through [:browser, :setup_complete]

    ash_authentication_live_session :authenticated,
      on_mount: {JidokaWeb.LiveUserAuth, :live_user_required} do
      live "/agents", AgentWorkbenchLive, :index
      live "/agents/new", AgentWorkbenchLive, :new
      live "/agents/:agent", AgentWorkbenchLive, :show
      live "/agents/:agent/:panel", AgentWorkbenchLive, :show
      live "/actions", ActionWorkbenchLive, :index
      live "/actions/:action", ActionWorkbenchLive, :show
      live "/system", SystemWorkbenchLive, :index
      live "/settings", SettingsLive, :index
    end
  end

  scope "/api", JidokaWeb do
    pipe_through :api

    post "/agents/:agent_id/ingress/signals", IngressController, :create
  end

  scope "/api" do
    pipe_through [:api, :mcp_api]

    forward "/mcp", Arbor.MCP.HttpPlug,
      runtime: JidokaMCP.Runtime,
      handler_opts: {JidokaMCP.Handler, :request_options, []},
      principal_id: {JidokaMCP.Handler, :principal_id, []},
      protocol_mode: :prefer_modern,
      server_info: %{name: "jidoka", version: "0.1.0"},
      allowed_hosts: :any
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:jidoka, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/admin", JidokaWeb.Admin do
      pipe_through :browser

      live "/", DashboardLive, :index
    end

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: JidokaWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
