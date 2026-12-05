defmodule JidokaWeb.Routes do
  @moduledoc "Mounts Jidoka in a Phoenix router using the host's LiveView socket."

  @behaviour Plug

  alias JidokaLink.BrowserAuth

  @doc "Adds the Jidoka surfaces to an existing Phoenix router."
  defmacro jidoka_routes(path, opts \\ []) do
    quote bind_quoted: [path: path, opts: opts] do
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
                           JidokaWeb.Routes.live_session_opts(
                             {JidokaWeb.LiveUserAuth, :live_no_user}
                           ) do
                live "/auth/user/magic_link", JidokaWeb.AuthConfirmationLive, :magic_link,
                  as: :jidoka_magic_link
              end
            end

            auth_routes JidokaWeb.AuthController, [],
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
                         JidokaWeb.Routes.live_session_opts(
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
                       JidokaWeb.Routes.live_session_opts(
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
                       JidokaWeb.Routes.live_session_opts(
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

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, :capture_mount), do: Plug.Conn.put_private(conn, :jidoka_prefix, prefix(conn))

  @doc false
  def live_session_opts(hook, auth \\ nil) do
    [
      session: {__MODULE__, :session, [auth]},
      root_layout: {JidokaWeb.Layouts, :root},
      on_mount: [if(auth, do: {JidokaWeb.HostAuth, auth}, else: BrowserAuth), hook]
    ]
  end

  @doc false
  def session(conn, nil) do
    Map.put(BrowserAuth.session(conn), "jidoka_prefix", prefix(conn))
  end

  def session(conn, adapter) do
    %{"jidoka_host_session" => adapter.session(conn), "jidoka_prefix" => prefix(conn)}
  end

  @doc false
  def sign_out_session(conn) do
    Map.put(session(conn, nil), "sign_out_path", path(conn, BrowserAuth.route_paths().sign_out))
  end

  @doc false
  def prefix(%Plug.Conn{private: %{jidoka_prefix: prefix}}), do: prefix

  def prefix(%Plug.Conn{} = conn) do
    script = Enum.map_join(conn.script_name, "", &("/" <> &1))
    script <> (conn.private[:jidoka_mount] || "")
  end

  def prefix(%{assigns: assigns}), do: prefix(assigns)
  def prefix(%{jidoka_prefix: prefix}), do: prefix
  def prefix(_context), do: ""

  @doc false
  def path(path), do: path

  @doc false
  def path(context, path) do
    case prefix(context) do
      "" -> path
      prefix when path == "/" -> prefix
      prefix -> prefix <> path
    end
  end

  @doc false
  def socket_path(conn) do
    script = Enum.map_join(conn.script_name, "", &("/" <> &1))
    script <> (conn.private[:jidoka_socket_path] || "/live")
  end

  @doc false
  def mount_path_info(conn) do
    mount = String.split(conn.private[:jidoka_mount] || "", "/", trim: true)
    Enum.drop(conn.path_info, length(mount))
  end

  @doc false
  def static_path(path), do: path

  @doc false
  def asset_path(conn, "/" <> path = original) do
    if conn.private[:jidoka_standalone] != false do
      JidokaWeb.Endpoint.static_path(original)
    else
      manifest = Application.app_dir(:jidoka, "priv/static/cache_manifest.json")

      asset =
        with {:ok, content} <- File.read(manifest),
             {:ok, %{"latest" => latest}} <- JSON.decode(content) do
          Map.get(latest, path, path)
        else
          _ -> path
        end

      path(conn, "/" <> asset)
    end
  end
end
