defmodule Jidoka.Accounts.DevelopmentSeedTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.{DevelopmentSeed, Domain, User}

  @config [email: "owner@jidoka.local", password: "jidoka local development"]

  test "creates one completed owner and remains idempotent" do
    assert :ok = DevelopmentSeed.ensure_owner(@config)
    assert :ok = DevelopmentSeed.ensure_owner(@config)

    assert {:ok, [user]} = Ash.read(User, domain: Domain, authorize?: false)
    assert to_string(user.email) == "owner@jidoka.local"
    assert user.account_slot == "owner"
    assert user.onboarding_completed_at

    strategy =
      AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    assert {:ok, signed_in_user} =
             AshAuthentication.Strategy.action(strategy, :sign_in, %{
               "email" => "owner@jidoka.local",
               "password" => "jidoka local development"
             })

    assert signed_in_user.id == user.id
  end

  test "does not replace an existing owner" do
    assert :ok =
             DevelopmentSeed.ensure_owner(
               email: "first@jidoka.local",
               password: "first local development password"
             )

    assert :ok = DevelopmentSeed.ensure_owner(@config)

    assert {:ok, [user]} = Ash.read(User, domain: Domain, authorize?: false)
    assert to_string(user.email) == "first@jidoka.local"
  end
end
