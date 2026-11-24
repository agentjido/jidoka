defmodule JidokaLink.BrowserAuth do
  @moduledoc "Provides the browser authentication hooks and keeps account access inside JidokaLink."

  @behaviour Plug
  @behaviour Phoenix.VerifiedRoutes

  alias AshAuthentication.Phoenix.{Controller, LiveSession, Router, StrategyRouter}
  alias Jidoka.Accounts.User

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, :load_session), do: AshAuthentication.Phoenix.Plug.load_from_session(conn, [])
  def call(conn, opts), do: StrategyRouter.call(conn, strategy_opts(opts))

  @impl Phoenix.VerifiedRoutes
  def formatted_routes(opts), do: StrategyRouter.formatted_routes(strategy_opts(opts))

  @impl Phoenix.VerifiedRoutes
  def verified_route?(opts, path), do: StrategyRouter.verified_route?(strategy_opts(opts), path)

  def live_session_opts(hook) do
    [session: {__MODULE__, :session, []}, on_mount: [__MODULE__, hook]]
  end

  def session(conn), do: LiveSession.generate_session(conn)
  def auth_session(conn, session), do: Router.generate_session(conn, session)

  def on_mount(:default, params, session, socket),
    do: LiveSession.on_mount(:default, params, session, socket)

  defdelegate store_in_session(conn, user), to: AshAuthentication.Plug.Helpers
  def clear_session(conn), do: Controller.clear_session(conn, :jidoka)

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
