defmodule Jidoka.Authentication.Secrets do
  @moduledoc false

  use AshAuthentication.Secret

  @impl true
  def secret_for(
        [:authentication, :tokens, :signing_secret],
        Jidoka.Accounts.User,
        _opts,
        _context
      ) do
    with endpoint when is_list(endpoint) <-
           Application.get_env(:jidoka, JidokaWeb.Endpoint, []),
         secret when is_binary(secret) <- Keyword.get(endpoint, :secret_key_base) do
      derived = :crypto.mac(:hmac, :sha256, secret, "jidoka-authentication-v1")
      {:ok, Base.url_encode64(derived, padding: false)}
    else
      _missing -> :error
    end
  end
end
