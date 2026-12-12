defmodule JidokaLink.BrowserAuth do
  @moduledoc "Provides the browser authentication hooks and keeps account access inside JidokaLink."

  @behaviour Plug
  @behaviour Phoenix.VerifiedRoutes

  import Plug.Conn

  alias AshAuthentication.Plug.Helpers
  alias AshAuthentication.Phoenix.StrategyRouter
  alias AshAuthentication.{Info, Strategy, TokenResource}
  alias Jidoka.Accounts
  alias Jidoka.Accounts.User
  alias Jidoka.Authentication

  @session_key "jidoka_user_token"
  @legacy_key "user_token"
  @provider_link_key "jidoka_provider_link"
  @providers %{"github" => :github, "google" => :google}

  @doc false
  def route_paths do
    %{
      auth: Authentication.auth_routes_prefix(),
      sign_in: Authentication.sign_in_path(),
      sign_out: Authentication.sign_out_path(),
      register: Authentication.register_path(),
      registration?: Authentication.password_registration?()
    }
  end

  @doc false
  defdelegate local_device_authentication?(), to: Authentication

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, :load_session), do: assign(conn, :jidoka_user, authenticate(token(conn)))

  def call(%{path_info: ["user", "magic_link" | _]} = conn, opts) do
    if magic_link?(conn) do
      StrategyRouter.call(conn, strategy_opts(opts))
    else
      conn |> send_resp(404, "") |> halt()
    end
  end

  def call(%{path_info: ["user", provider | rest]} = conn, opts)
      when provider in ["github", "google"] do
    if oauth_provider?(conn, provider) do
      conn
      |> provider_context(provider, rest)
      |> StrategyRouter.call(strategy_opts(opts))
    else
      conn |> send_resp(404, "") |> halt()
    end
  end

  def call(conn, opts), do: StrategyRouter.call(conn, strategy_opts(opts))

  @doc false
  def user_resource, do: User

  @doc false
  def magic_link?(%{private: %{jidoka_standalone: true}}), do: magic_link_enabled?()
  def magic_link?(_conn), do: false

  @doc false
  def magic_link_enabled? do
    Application.get_env(:jidoka, :auth_mail_delivery, false) and
      is_binary(Application.get_env(:jidoka, :auth_origin))
  end

  @doc false
  def request_magic_link(email) when is_binary(email) do
    email = String.trim(email)
    _result = Accounts.provision_owner_for_email(email)

    with {:ok, %User{email: owner_email}} <- Accounts.owner(),
         true <- String.downcase(to_string(owner_email)) == String.downcase(email) do
      strategy = Info.strategy!(User, :magic_link)
      Strategy.action(strategy, :request, %{email: email}, [])
    else
      _other -> :ok
    end
  end

  @doc "Builds an owner sign-in link for a request on the loopback listener."
  def local_sign_in_link(conn, email) do
    if local_sign_in_request?(conn), do: Accounts.local_sign_in_link(email), else: :error
  end

  defp local_sign_in_request?(%Plug.Conn{
         private: %{jidoka_standalone: true, phoenix_endpoint: endpoint},
         host: host,
         remote_ip: ip
       }) do
    host in ["localhost", "127.0.0.1", "::1"] and loopback?(ip) and
      case Enum.reject([endpoint.config(:http), endpoint.config(:https)], &(&1 in [nil, false])) do
        [] -> false
        listeners -> Enum.all?(listeners, &loopback?(&1[:ip]))
      end
  end

  defp local_sign_in_request?(_conn), do: false

  defp loopback?({127, _b, _c, _d}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?(_ip), do: false

  @doc false
  def owner_email_configured?, do: is_binary(Application.get_env(:jidoka, :owner_email))

  @doc false
  def providers do
    configured = Application.get_env(:jidoka, :auth_providers, %{})
    for {name, strategy} <- Enum.sort(@providers), Map.has_key?(configured, strategy), do: name
  end

  @doc false
  def begin_provider_link(%{assigns: %{jidoka_user: %User{node_owner: true}}} = conn, provider) do
    with true <- oauth_provider?(conn, provider),
         token when is_binary(token) <- token(conn) do
      strategy = Info.strategy!(User, Map.fetch!(@providers, provider))
      fingerprint = :crypto.hash(:sha256, token)

      request = %{
        provider: provider,
        fingerprint: fingerprint,
        expires: System.system_time(:second) + 600
      }

      conn
      |> put_session(@provider_link_key, request)
      |> then(&Strategy.plug(strategy, :request, &1))
      |> case do
        %{state: :sent} = conn -> {:ok, conn}
        _other -> {:error, :provider_request_failed}
      end
    else
      _other -> {:error, :provider_request_failed}
    end
  end

  def begin_provider_link(_conn, _provider), do: {:error, :provider_request_failed}

  defp oauth_provider?(%{private: %{jidoka_standalone: true}}, provider),
    do: provider in providers()

  defp oauth_provider?(_conn, _provider), do: false

  defp provider_context(conn, provider, ["callback"]) do
    request = get_session(conn, @provider_link_key)
    token = token(conn)
    conn = delete_session(conn, @provider_link_key)

    with %{provider: ^provider, fingerprint: fingerprint, expires: expires} <- request,
         true <- System.system_time(:second) < expires,
         %User{id: id, node_owner: true} <- conn.assigns[:jidoka_user],
         true <-
           is_binary(token) and
             Plug.Crypto.secure_compare(fingerprint, :crypto.hash(:sha256, token)) do
      conn
      |> put_private(:jidoka_provider_link?, true)
      |> Ash.PlugHelpers.set_context(%{jidoka_provider_link_owner: id})
    else
      _other -> conn
    end
  end

  defp provider_context(conn, _provider, _rest), do: delete_session(conn, @provider_link_key)

  @impl Phoenix.VerifiedRoutes
  def formatted_routes(opts), do: StrategyRouter.formatted_routes(strategy_opts(opts))

  @impl Phoenix.VerifiedRoutes
  def verified_route?(opts, path), do: StrategyRouter.verified_route?(strategy_opts(opts), path)

  @doc false
  def session(conn) do
    %{
      @session_key => token(conn),
      "jidoka_local_sign_in_email" =>
        if(local_sign_in_request?(conn), do: Accounts.local_sign_in_email())
    }
  end

  def on_mount(:default, _params, session, socket) do
    socket =
      Phoenix.Component.assign(socket,
        jidoka_session_token: session[@session_key],
        jidoka_user: authenticate(session[@session_key]),
        jidoka_prefix: session["jidoka_prefix"] || ""
      )

    {:cont, socket}
  end

  @doc false
  def live_owner?(%{jidoka_user: %User{id: id}, jidoka_session_token: token}) do
    match?(%User{id: ^id, node_owner: true}, authenticate(token))
  end

  def live_owner?(_assigns), do: false

  def store_in_session(conn, user) do
    conn
    |> configure_session(renew: true)
    |> put_session(@session_key, user.__metadata__.token)
  end

  def clear_session(conn) do
    if token = token(conn) do
      resource = Info.authentication_tokens_token_resource!(User)
      :ok = TokenResource.Actions.revoke(resource, token)
    end

    conn
    |> delete_session(@session_key)
    |> delete_session(:jidoka_return_to)
    |> delete_session(@provider_link_key)
    |> clear_legacy_session()
  end

  defp clear_legacy_session(%{private: %{jidoka_standalone: true}} = conn),
    do: delete_session(conn, @legacy_key)

  defp clear_legacy_session(conn), do: conn

  defp token(conn) do
    get_session(conn, @session_key) ||
      if(conn.private[:jidoka_standalone] == true, do: get_session(conn, @legacy_key))
  end

  defp authenticate(token) when is_binary(token) do
    case Helpers.authenticate_resource_from_session(User, %{@legacy_key => token}, :jidoka, []) do
      {:ok, user} -> user
      _failure -> nil
    end
  end

  defp authenticate(_token), do: nil

  @doc "Builds grants for one Agent ID from the authenticated browser owner scope."
  def agent_context(scope, agent_id),
    do: JidokaLink.authentication({:agent_context, scope, agent_id})

  @doc "Builds a grant for one Chat operation from the authenticated browser owner scope."
  def chat_context(scope, operation, target),
    do: JidokaLink.authentication({:chat_context, scope, operation, target})

  @doc "Builds catalog grants from a visible Chat room and its Agents."
  def chat_catalog_context(scope, room_id),
    do: JidokaLink.authentication({:chat_catalog_context, scope, room_id})

  @doc "Returns the path and password confirmation requirement for a browser form."
  def password_form(action), do: JidokaLink.authentication({:password_form, action})

  def claim_local_owner(%Plug.Conn{remote_ip: ip}, name, email),
    do: JidokaLink.authentication({:claim_local_owner, ip, name, email})

  def sign_in_local_owner(%Plug.Conn{remote_ip: ip}),
    do: JidokaLink.authentication({:sign_in_local_owner, ip})

  defp strategy_opts(opts), do: Keyword.put(opts, :resources, [User])
end
