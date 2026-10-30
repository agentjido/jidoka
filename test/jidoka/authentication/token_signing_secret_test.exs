defmodule Jidoka.Authentication.TokenSigningSecretTest do
  use ExUnit.Case, async: true

  alias Jidoka.Authentication.TokenSigningSecret
  alias Jidoka.Vault

  test "gets the token signing secret from the vault" do
    expected =
      :authentication_tokens
      |> Vault.derive_key!()
      |> Base.url_encode64(padding: false)

    assert {:ok, ^expected} =
             TokenSigningSecret.secret_for(
               [:authentication, :tokens, :signing_secret],
               Jidoka.Accounts.User,
               [],
               %{}
             )
  end

  test "derives one stable key for the authentication token purpose" do
    first = Vault.derive_key!(:authentication_tokens)

    assert byte_size(first) == 32
    assert Vault.derive_key!(:authentication_tokens) == first
  end
end
