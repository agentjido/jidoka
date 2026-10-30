defmodule Jidoka.Accounts.AuthenticationSecrets do
  @moduledoc false

  use AshAuthentication.Secret

  @impl true
  def secret_for(
        [:authentication, :tokens, :signing_secret],
        Jidoka.Accounts.User,
        _opts,
        _context
      ) do
    with secret when is_binary(secret) <-
           Application.get_env(:jidoka, :authentication_signing_secret) do
      derived = :crypto.mac(:hmac, :sha256, secret, "jidoka-authentication-v1")
      {:ok, Base.url_encode64(derived, padding: false)}
    else
      _missing -> :error
    end
  end
end
