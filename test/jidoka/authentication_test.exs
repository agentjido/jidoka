defmodule Jidoka.AuthenticationProfileTest do
  use ExUnit.Case, async: true

  @moduletag :unit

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

  test "the compiled profile exposes consistent capabilities" do
    capabilities = %{
      desktop: %{local_device_authentication?: true, password_registration?: false},
      hosted: %{local_device_authentication?: false, password_registration?: true}
    }

    expected = Map.fetch!(capabilities, Jidoka.Authentication.profile())

    assert Jidoka.Authentication.local_device_authentication?() ==
             expected.local_device_authentication?

    assert Jidoka.Authentication.password_registration?() == expected.password_registration?
  end
end

defmodule Jidoka.AuthenticationRegistrationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.{Domain, User}

  test "authentication registration permits only one owner" do
    strategy = AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    assert {:ok, first} = register(strategy, "owner@example.test")
    assert first.node_owner
    assert {:error, error} = register(strategy, "other@example.test")
    assert is_exception(error)
    assert {:ok, [stored]} = Ash.read(User, domain: Domain, authorize?: false)
    assert stored.id == first.id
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

    AshAuthentication.Strategy.action(strategy, :register, params, [])
  end
end
