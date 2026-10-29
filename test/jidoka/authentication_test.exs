defmodule Jidoka.AuthenticationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.User

  test "the compiled profile has its own strategy and shared public routes" do
    profile = Jidoka.Authentication.profile()

    assert profile in [:desktop, :hosted]
    assert Jidoka.Authentication.strategy() == expected_strategy(profile)
    assert Jidoka.Authentication.sign_in_path() == "/sign-in"
    assert Jidoka.Authentication.register_path() == "/register"
    assert Jidoka.Authentication.sign_out_path() == "/sign-out"
    assert Jidoka.Authentication.auth_routes_prefix() == "/auth"
  end

  test "the database permits only one user" do
    strategy = AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    assert {:ok, first} = register(strategy, "owner@example.test")
    assert first.account_slot == "owner"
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

  defp expected_strategy(:desktop), do: :desktop_password
  defp expected_strategy(:hosted), do: :hosted_password
end
