defmodule JidokaWeb.Router do
  use JidokaWeb, :router
  import AshAuthentication.Phoenix.Router, only: [auth_routes: 3]
  alias JidokaLink.BrowserAuth

  @auth_routes_prefix Link.authentication(:auth_routes_prefix)
  @sign_in_path Link.authentication(:sign_in_path)
  @sign_out_path Link.authentication(:sign_out_path)
  @register_route if(Link.authentication(:password_registration?),
                    do: Link.authentication(:register_path)
                  )
  @sign_out_session %{"overrides" => [JidokaWeb.AuthOverrides], "sign_out_path" => @sign_out_path}

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {JidokaWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug BrowserAuth, :load_session
    plug JidokaWeb.Plugs.RegistrationGate
  end

  pipeline :setup_incomplete do
    plug JidokaWeb.Plugs.OnboardingGate, surface: :onboarding
  end

  pipeline :setup_complete do
    plug JidokaWeb.Plugs.OnboardingGate, surface: :protected
  end

  forward "/api/mcp", JidokaLink.MCP
  forward "/api/a2a", JidokaLink.A2A

  scope "/", alias: false do
    pipe_through :browser

    post "/auth/local-device/claim", JidokaWeb.LocalDeviceController, :claim
    post "/auth/local-device/sign-in", JidokaWeb.LocalDeviceController, :sign_in

    auth_routes JidokaWeb.AuthController, [],
      path: @auth_routes_prefix,
      strategy_router_plug: BrowserAuth

    delete @sign_out_path, JidokaWeb.AuthController, :sign_out, as: :auth

    live_session :auth_sign_out,
      session: {BrowserAuth, :auth_session, [@sign_out_session]},
      on_mount: BrowserAuth do
      live @sign_out_path, AshAuthentication.Phoenix.SignOutLive, :sign_out, as: :auth_sign_out
    end

    live_session :auth_sign_in,
                 BrowserAuth.live_session_opts({JidokaWeb.LiveUserAuth, :live_no_user}) do
      live @sign_in_path, JidokaWeb.SignInLive, :sign_in, as: :auth

      if @register_route do
        live @register_route, JidokaWeb.SignInLive, :register, as: :auth_register
      end
    end
  end

  scope "/", JidokaWeb do
    pipe_through [:browser, :setup_incomplete]

    get "/onboarding", PageController, :legacy_onboarding

    live_session :onboarding,
                 BrowserAuth.live_session_opts({JidokaWeb.LiveUserAuth, :live_optional_user}) do
      live "/", OnboardingLive, :index
    end
  end

  scope "/", JidokaWeb do
    pipe_through [:browser, :setup_complete]

    get "/chat/:room/messages/:message/attachments/:attachment", ChatAttachmentController, :show

    live_session :authenticated,
                 BrowserAuth.live_session_opts({JidokaWeb.LiveUserAuth, :live_user_required}) do
      live "/chat", ChatLive, :index
      live "/chat/:room", ChatLive, :show
      live "/agents", AgentWorkbenchLive, :index
      live "/agents/operator", ChatLive, :operator
      live "/agents/:agent", AgentWorkbenchLive, :show
      live "/actions", ActionWorkbenchLive, :index
      live "/actions/:action", ActionWorkbenchLive, :show
      live "/system", SystemWorkbenchLive, :index
      live "/settings", SettingsLive, :index
    end
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:jidoka, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev", JidokaWeb do
      pipe_through :browser

      live_session :chat_component_preview,
                   BrowserAuth.live_session_opts({JidokaWeb.LiveUserAuth, :live_optional_user}) do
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
