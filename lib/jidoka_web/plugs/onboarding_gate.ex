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
    case Link.onboarding({:access, :onboarding, conn.assigns[:current_user]}) do
      :allow ->
        conn

      {:deny, :already_complete} ->
        conn
        |> redirect(to: entry_path(conn.assigns[:current_user]))
        |> halt()

      {:deny, _reason} ->
        conn
        |> redirect(to: Link.authentication(:sign_in_path))
        |> halt()
    end
  end

  def call(conn, :protected) do
    case Link.onboarding({:access, :protected, conn.assigns[:current_user]}) do
      :allow ->
        conn

      {:deny, _reason} ->
        conn
        |> redirect(to: "/")
        |> halt()
    end
  end

  def entry_path(nil), do: Link.authentication(:sign_in_path)

  def entry_path(user) do
    case Link.onboarding({:status, user}) do
      {:ok, %{completed?: false}} -> ~p"/"
      {:ok, %{agent_id: id}} when is_binary(id) -> operator_path(user, id)
      _status -> ~p"/agents"
    end
  end

  def operator_path(user, id) do
    case Link.chat({:open_agent_dm, user, id}) do
      {:ok, room} -> ~p"/chat/#{room.id}"
      {:error, _reason} -> ~p"/agents/#{id}"
    end
  end
end
