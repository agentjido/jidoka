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
      {:ok, conn: register_and_log_in_user(conn)}
    end
  end

  @doc "Registers the one test user and stores its AshAuthentication token in the session."
  def register_and_log_in_user(conn) do
    {:ok, user} = register_incomplete_user()
    :ok = complete_global_onboarding()

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> AshAuthentication.Phoenix.Plug.store_in_session(user)
  end

  @doc "Registers the one test user without completing onboarding."
  def register_incomplete_user do
    strategy =
      AshAuthentication.Info.strategy!(
        Jidoka.Accounts.User,
        Jidoka.Authentication.strategy()
      )

    email = "owner-#{System.unique_integer([:positive])}@example.test"

    params = %{
      "email" => email,
      "password" => "correct horse battery staple"
    }

    params =
      if strategy.confirmation_required? do
        Map.put(params, "password_confirmation", "correct horse battery staple")
      else
        params
      end

    AshAuthentication.Strategy.action(strategy, :register, params, [])
  end

  @doc "Sets the completion flag for tests that enter the product after setup."
  def complete_global_onboarding, do: Jidoka.Settings.put("onboarding.completed", true)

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
