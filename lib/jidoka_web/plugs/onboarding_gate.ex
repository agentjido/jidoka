defmodule JidokaWeb.Plugs.OnboardingGate do
  @moduledoc false

  @behaviour Plug

  import Phoenix.Controller, only: [redirect: 2]
  import Plug.Conn

  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding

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
    case Onboarding.access(:onboarding, conn.assigns[:current_user]) do
      :allow ->
        conn

      {:deny, :already_complete} ->
        conn
        |> redirect(to: completed_entry_path(conn))
        |> halt()

      {:deny, _reason} ->
        conn
        |> redirect(to: Jidoka.Authentication.sign_in_path())
        |> halt()
    end
  end

  def call(conn, :protected) do
    case Onboarding.access(:protected, conn.assigns[:current_user]) do
      :allow ->
        conn

      {:deny, _reason} ->
        conn
        |> redirect(to: "/")
        |> halt()
    end
  end

  defp completed_entry_path(%Plug.Conn{assigns: %{current_user: %User{}}}), do: "/agents"
  defp completed_entry_path(_conn), do: Jidoka.Authentication.sign_in_path()
end
