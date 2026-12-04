defmodule Jidoka.Accounts.ProviderSignInTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Accounts.{IdentityBinding, ProviderSignIn, User}

  @moduletag :unit
  @owner %User{id: "owner-1", node_owner: true}
  @binding %IdentityBinding{user_id: "owner-1", strategy: "github", subject: "12345"}

  test "scopes a bound sign-in to the owner and removes provider token fields" do
    expect(Ash, :read_one, fn %{resource: IdentityBinding, filter: filter}, _opts ->
      assert inspect(filter) =~ "github"
      assert inspect(filter) =~ "12345"
      {:ok, @binding}
    end)

    expect(Ash, :read_one, fn %{resource: User}, _opts -> {:ok, @owner} end)

    prepared = ProviderSignIn.prepare(query(), [provider: "github"], nil)

    assert Ash.Query.get_argument(prepared, :oauth_tokens) == %{}
    assert Ash.Query.get_argument(prepared, :user_info) == %{"sub" => "12345"}
    assert inspect(prepared.filter) =~ "owner-1"
  end

  test "does not resolve a caller when a requested binding cannot be created" do
    expect(Ash, :create, fn IdentityBinding, attrs, _opts ->
      assert attrs == %{strategy: "github", subject: "12345", user_id: "owner-1"}
      {:error, :conflict}
    end)

    expect(Ash, :read_one, fn %{resource: IdentityBinding}, _opts -> {:ok, nil} end)

    prepared =
      query()
      |> Ash.Query.set_context(%{jidoka_provider_link_owner: @owner.id})
      |> ProviderSignIn.prepare([provider: "github"], nil)

    assert prepared.filter.expression == false
  end

  defp query do
    User
    |> Ash.Query.new()
    |> Ash.Query.set_argument(:user_info, %{"sub" => "12345", "email_verified" => true})
    |> Ash.Query.set_argument(:oauth_tokens, %{"access_token" => "fixture"})
  end
end
