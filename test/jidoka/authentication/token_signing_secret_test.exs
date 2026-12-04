defmodule Jidoka.Authentication.TokenSigningSecretTest do
  use ExUnit.Case, async: true

  alias Jidoka.Authentication.TokenSigningSecret

  test "provides a stable 256-bit signing secret through the Ash callback" do
    assert {:ok, first} =
             AshAuthentication.Secret.secret_for(
               TokenSigningSecret,
               [:authentication, :tokens, :signing_secret],
               Jidoka.Accounts.User,
               [],
               %{}
             )

    assert {:ok, second} =
             AshAuthentication.Secret.secret_for(
               TokenSigningSecret,
               [:authentication, :tokens, :signing_secret],
               Jidoka.Accounts.User,
               [],
               %{}
             )

    assert second == first
    assert {:ok, decoded} = Base.url_decode64(first, padding: false)
    assert byte_size(decoded) == 32
  end

  @tag :unit
  test "rejects secret paths that it does not own" do
    assert :error =
             AshAuthentication.Secret.secret_for(
               TokenSigningSecret,
               [:authentication, :strategies, :password, :client_secret],
               Jidoka.Accounts.User,
               [],
               %{}
             )
  end
end
