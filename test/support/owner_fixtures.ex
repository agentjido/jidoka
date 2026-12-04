defmodule JidokaTest.OwnerFixtures do
  @moduledoc false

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
end
