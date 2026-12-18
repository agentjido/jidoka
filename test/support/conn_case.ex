defmodule JidokaWeb.ConnCase do
  use Boundary, top_level?: true, check: [in: false, out: false]

  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  PostgreSQL tests use the SQL sandbox. Desktop tests use the synchronous
  SQLite test group.
  """

  use ExUnit.CaseTemplate

  alias AshAuthentication.Phoenix.Plug, as: AuthPlug

  using do
    quote do
      # The default endpoint for testing
      use Phoenix.VerifiedRoutes,
        endpoint: JidokaWeb.Endpoint,
        router: JidokaWeb.Router,
        statics: JidokaWeb.static_paths()

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import JidokaWeb.ConnCase
    end
  end

  setup tags do
    Jidoka.StorageCase.setup_sandbox(tags)

    conn = Phoenix.ConnTest.build_conn()

    if tags[:authenticated] == false do
      {:ok, conn: conn}
    else
      owner = register_onboarded_owner!()
      {:ok, conn: log_in_user(conn, owner), owner: owner}
    end
  end

  @doc "Registers the one test user and stores its AshAuthentication token in the session."
  def register_and_log_in_user(conn) do
    log_in_user(conn, register_onboarded_owner!())
  end

  @doc "Stores the session for an existing test owner."
  def log_in_user(conn, user) do
    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AuthPlug.store_in_session(user)
  end

  defdelegate register_incomplete_user(), to: JidokaTest.OwnerFixtures
  defdelegate complete_global_onboarding(), to: JidokaTest.OwnerFixtures

  defp register_onboarded_owner! do
    {:ok, owner} = register_incomplete_user()
    :ok = complete_global_onboarding()
    owner
  end

  @doc "Opens the direct message with an Agent and follows it to the room address."
  defmacro live_dm(conn, agent \\ "operator") do
    quote do
      case Phoenix.LiveViewTest.live(unquote(conn), "/chat/dm/" <> unquote(agent)) do
        {:error, {kind, %{to: to}}} when kind in [:redirect, :live_redirect] ->
          Phoenix.LiveViewTest.live(unquote(conn), to)

        result ->
          result
      end
    end
  end
end
