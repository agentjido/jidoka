defmodule JidokaWeb.RouteDefinitions do
  @moduledoc false

  @doc "Adds the Jidoka surfaces to an existing Phoenix router."
  defmacro jidoka_routes(path, opts \\ []) do
    # auth_routes stores the controller name in the strategy plug options.
    controller = callback(quote(do: JidokaWeb.AuthController), __CALLER__)

    quote bind_quoted: [path: path, opts: opts, controller: controller] do
      require JidokaWeb.RouteDefinitions
      import AshAuthentication.Phoenix.Router, only: [auth_routes: 3]
      import Phoenix.LiveView.Router
      alias JidokaLink.BrowserAuth

      @jidoka_auth_routes BrowserAuth.route_paths()

      browser = Keyword.get(opts, :browser, :browser)
      standalone = Keyword.get(opts, :standalone, false)
      auth = Keyword.get(opts, :auth)
      mount = Phoenix.Router.scoped_path(__MODULE__, path) |> String.trim_trailing("/")
      socket_path = Keyword.get(opts, :socket_path, "/live")

      pipeline :jidoka_browser do
        plug :put_root_layout, html: {JidokaWeb.Layouts, :root}
        plug JidokaWeb.Routes, :capture_mount

        if auth do
          plug JidokaWeb.HostAuth, auth
        else
          plug BrowserAuth, :load_session
          plug JidokaWeb.Plugs.RegistrationGate
        end
      end

      pipeline :jidoka_setup_incomplete do
        plug JidokaWeb.Plugs.OnboardingGate, surface: :onboarding
      end

      pipeline :jidoka_setup_complete do
        plug JidokaWeb.Plugs.OnboardingGate, surface: :protected
      end

      scope path,
        alias: false,
        private: %{
          jidoka_mount: mount,
          jidoka_socket_path: socket_path,
          jidoka_standalone: standalone
        } do
        forward "/api/mcp", JidokaLink.MCP
        forward "/api/a2a", JidokaLink.A2A

        unless standalone do
          get "/link/websocket", JidokaWeb.LinkUpgrade, :upgrade

          for path <- ~w(assets fonts images) do
            forward "/" <> path, JidokaWeb.StaticAssets, path
          end
        end

        unless auth do
          scope "/", alias: false do
            pipe_through [browser, :jidoka_browser]

            post "/auth/local-device/claim", JidokaWeb.LocalDeviceController, :claim
            post "/auth/local-device/sign-in", JidokaWeb.LocalDeviceController, :sign_in

            if standalone do
              post "/auth/user/magic_link/request", JidokaWeb.AuthController, :request_magic_link
              post "/auth/providers/:provider/link", JidokaWeb.AuthController, :link_provider

              # Declared before auth_routes, which matches every path under /auth.
              live_session :jidoka_magic_link,
                           JidokaWeb.RouteDefinitions.live_session_opts(
                             {JidokaWeb.LiveUserAuth, :live_no_user}
                           ) do
                live "/auth/user/magic_link", JidokaWeb.AuthConfirmationLive, :magic_link,
                  as: :jidoka_magic_link
              end
            end

            auth_routes controller, [],
              path: @jidoka_auth_routes.auth,
              strategy_router_plug: BrowserAuth

            delete @jidoka_auth_routes.sign_out, JidokaWeb.AuthController, :sign_out, as: :auth

            live_session :jidoka_auth_sign_out,
              session: {JidokaWeb.Routes, :sign_out_session, []},
              root_layout: {JidokaWeb.Layouts, :root},
              on_mount: BrowserAuth do
              live @jidoka_auth_routes.sign_out, JidokaWeb.AuthConfirmationLive, :sign_out,
                as: :auth_sign_out
            end

            live_session :jidoka_auth_sign_in,
                         JidokaWeb.RouteDefinitions.live_session_opts(
                           {JidokaWeb.LiveUserAuth, :live_no_user}
                         ) do
              live @jidoka_auth_routes.sign_in, JidokaWeb.SignInLive, :sign_in, as: :auth

              if @jidoka_auth_routes.registration? do
                live @jidoka_auth_routes.register, JidokaWeb.SignInLive, :register,
                  as: :auth_register
              end
            end
          end
        end

        scope "/", JidokaWeb do
          pipe_through [browser, :jidoka_browser, :jidoka_setup_incomplete]

          get "/onboarding", PageController, :legacy_onboarding

          live_session :jidoka_onboarding,
                       JidokaWeb.RouteDefinitions.live_session_opts(
                         {JidokaWeb.LiveUserAuth, :live_optional_user},
                         auth
                       ) do
            live "/", OnboardingLive, :index
          end
        end

        scope "/", JidokaWeb do
          pipe_through [browser, :jidoka_browser, :jidoka_setup_complete]

          get "/chat/:room/messages/:message/attachments/:attachment",
              ChatAttachmentController,
              :show

          live_session :jidoka_authenticated,
                       JidokaWeb.RouteDefinitions.live_session_opts(
                         {JidokaWeb.LiveUserAuth, :live_user_required},
                         auth
                       ) do
            live "/chat", ChatLive, :index
            live "/chat/dm/:agent", ChatLive, :dm
            live "/chat/:room", ChatLive, :show
            live "/agents", AgentWorkbenchLive, :index
            live "/agents/:agent", AgentWorkbenchLive, :show
            live "/actions", ActionWorkbenchLive, :index
            live "/actions/:action", ActionWorkbenchLive, :show
            live "/system", SystemWorkbenchLive, :index
            live "/settings", SettingsLive, :index
          end
        end
      end
    end
  end

  # Phoenix stores these callback names in the router. Only a request invokes them.
  defmacro live_session_opts(hook, auth \\ nil) do
    session = callback(quote(do: JidokaWeb.Routes), __CALLER__)
    layout = callback(quote(do: JidokaWeb.Layouts), __CALLER__)
    host = callback(quote(do: JidokaWeb.HostAuth), __CALLER__)
    hook = callback(hook, __CALLER__)

    quote bind_quoted: [hook: hook, auth: auth, session: session, layout: layout, host: host] do
      [
        session: {session, :session, [auth]},
        root_layout: {layout, :root},
        on_mount: [if(auth, do: {host, auth}, else: JidokaLink.BrowserAuth), hook]
      ]
    end
  end

  defp callback(ast, caller) do
    Macro.expand_literals(ast, %{caller | function: {:__routes__, 0}})
  end
end
