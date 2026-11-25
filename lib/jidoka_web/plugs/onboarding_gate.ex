defmodule JidokaWeb.Plugs.OnboardingGate do
  @moduledoc false

  @behaviour Plug
  use JidokaWeb, :verified_routes

  import Phoenix.Controller, only: [redirect: 2]
  import Plug.Conn

  alias JidokaLink, as: Link

  @surfaces [:onboarding, :protected]

  @impl Plug
  def init(opts) do
    surface = Keyword.fetch!(opts, :surface)

    if surface in @surfaces,
      do: surface,
      else: raise(ArgumentError, "invalid onboarding gate surface: #{inspect(surface)}")
  end

  @impl Plug
  def call(conn, :onboarding) do
    case Link.onboarding({:access, :onboarding, conn.assigns[:jidoka_user]}) do
      :allow ->
        conn

      {:deny, :already_complete} ->
        conn
        |> redirect(to: entry_path(conn, conn.assigns[:jidoka_user]))
        |> halt()

      {:deny, _reason} ->
        conn
        |> redirect(to: JidokaWeb.path(conn, Link.authentication(:sign_in_path)))
        |> halt()
    end
  end

  def call(conn, :protected) do
    case Link.onboarding({:access, :protected, conn.assigns[:jidoka_user]}) do
      :allow ->
        conn

      {:deny, _reason} ->
        conn
        |> redirect(to: JidokaWeb.path(conn, ~p"/"))
        |> halt()
    end
  end

  def entry_path(conn, nil), do: JidokaWeb.path(conn, Link.authentication(:sign_in_path))

  def entry_path(conn, user) do
    case Link.onboarding({:status, user}) do
      {:ok, %{completed?: false}} -> JidokaWeb.path(conn, ~p"/")
      {:ok, %{agent_id: id}} when is_binary(id) -> JidokaWeb.path(conn, ~p"/agents/operator")
      _status -> JidokaWeb.path(conn, ~p"/agents")
    end
  end
end
