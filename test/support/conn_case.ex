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
      @endpoint JidokaWeb.Endpoint

      use JidokaWeb, :verified_routes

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

    AshAuthentication.Strategy.action(strategy, :register, params)
  end

  @doc "Completes the global onboarding state for tests that need the normal product."
  def complete_global_onboarding do
    model = "openai:gpt-5-mini"

    with {:ok, _snapshot} <- Jidoka.Onboarding.start("Jido"),
         {:ok, _snapshot} <-
           Jidoka.Onboarding.record_scan(%{
             source: :environment,
             provider: "openai",
             model: model
           }),
         {:ok, _snapshot} <- Jidoka.Onboarding.reconcile_owner(),
         {:ok, snapshot} <- Jidoka.Onboarding.snapshot(),
         {:ok, _snapshot} <- Jidoka.Onboarding.confirm_connection(snapshot.connection),
         {:ok, _snapshot} <-
           Jidoka.Onboarding.verify_connection(
             available_models: fn _opts -> [model] end,
             probe: fn ^model -> :ok end
           ),
         {:ok, _agent} <- Jidoka.Onboarding.provision_agent(),
         :ok <- Jidoka.Settings.put("onboarding.completed", true),
         {:ok, _guide} <- Jidoka.Onboarding.guide() do
      :ok
    end
  end
end
