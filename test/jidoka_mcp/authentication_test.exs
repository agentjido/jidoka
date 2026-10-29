defmodule JidokaMCP.AuthenticationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts.{Scope, User}
  alias JidokaMCP, as: MCP

  test "issues and authenticates a stored MCP token for the owner" do
    user = register_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()

    assert {:ok, token} = MCP.issue_token(user)
    assert {:ok, %Scope{user: authenticated_user, profile: profile}} = MCP.authenticate(token)

    assert authenticated_user.id == user.id
    assert profile == Jidoka.Authentication.profile()

    assert {:ok,
            %{
              "jidoka_api" => "mcp",
              "jidoka_profile" => token_profile,
              "purpose" => "user",
              "scope" => "mcp:catalog:read"
            }} = AshAuthentication.Jwt.peek(token)

    assert token_profile == Atom.to_string(profile)
  end

  test "rejects a valid user token that does not have the MCP scope" do
    user = register_user()

    assert {:ok, token, _claims} =
             AshAuthentication.Jwt.token_for_user(
               user,
               %{"purpose" => "user"},
               purpose: :user
             )

    assert {:error, :invalid_token} = MCP.authenticate(token)
  end

  test "revocation removes MCP access" do
    user = register_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()
    assert {:ok, token} = MCP.issue_token(user)
    assert {:ok, %Scope{}} = MCP.authenticate(token)

    assert :ok = MCP.revoke_token(token)
    assert {:error, :invalid_token} = MCP.authenticate(token)
  end

  test "rejects invalid tokens and non-owner principals" do
    assert {:error, :invalid_token} = MCP.authenticate(nil)
    assert {:error, :invalid_token} = MCP.authenticate("")
    assert {:error, :invalid_token} = MCP.authenticate("not-a-token")
    assert {:error, :invalid_token} = MCP.revoke_token("not-a-token")
    assert {:error, :invalid_principal} = MCP.issue_token(%User{account_slot: "member"})
  end

  test "does not issue an MCP token before global setup is complete" do
    user = register_user()
    assert {:error, :setup_required} = MCP.issue_token(user)
  end

  test "rejects an MCP token issued for another Jidoka profile" do
    user = register_user()
    :ok = JidokaWeb.ConnCase.complete_global_onboarding()

    assert {:ok, token, _claims} =
             AshAuthentication.Jwt.token_for_user(
               user,
               %{
                 "jidoka_api" => "mcp",
                 "jidoka_profile" => "wrong-profile",
                 "purpose" => "user",
                 "scope" => MCP.token_scope()
               },
               purpose: :user
             )

    assert {:error, :invalid_token} = MCP.authenticate(token)
  end

  test "keeps revocation behind the setup gate" do
    user = register_user()

    assert {:ok, token, _claims} =
             AshAuthentication.Jwt.token_for_user(
               user,
               %{
                 "jidoka_api" => "mcp",
                 "jidoka_profile" => Atom.to_string(Jidoka.Authentication.profile()),
                 "purpose" => "user",
                 "scope" => MCP.token_scope()
               },
               purpose: :user
             )

    assert {:error, :setup_required} = MCP.revoke_token(token)
  end

  defp register_user do
    strategy = AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    params = %{
      "email" => "owner-#{System.unique_integer([:positive])}@example.test",
      "password" => "correct horse battery staple"
    }

    params =
      if strategy.confirmation_required? do
        Map.put(params, "password_confirmation", "correct horse battery staple")
      else
        params
      end

    {:ok, user} = AshAuthentication.Strategy.action(strategy, :register, params)

    user
  end
end
