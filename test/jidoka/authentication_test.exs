defmodule Jidoka.AuthenticationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.User

  test "the compiled profile has its own strategy and shared public routes" do
    profile = Jidoka.Authentication.profile()
    strategies = %{desktop: :desktop_password, hosted: :hosted_password}

    assert profile in [:desktop, :hosted]
    assert Jidoka.Authentication.strategy() == Map.fetch!(strategies, profile)
    assert Jidoka.Authentication.sign_in_path() == "/sign-in"
    assert Jidoka.Authentication.register_path() == "/register"
    assert Jidoka.Authentication.sign_out_path() == "/sign-out"
    assert Jidoka.Authentication.auth_routes_prefix() == "/auth"
  end

  test "authentication registration permits only one owner" do
    strategy = AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    assert {:ok, first} = register(strategy, "owner@example.test")
    assert first.node_owner
    assert {:error, _error} = register(strategy, "other@example.test")
  end

  defp register(strategy, email) do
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
end
