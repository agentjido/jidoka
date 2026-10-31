defmodule Jidoka.Authentication.TokenSigningSecret do
  @moduledoc false

  use AshAuthentication.Secret

  @impl true
  def secret_for(
        [:authentication, :tokens, :signing_secret],
        _resource,
        _opts,
        _context
      ) do
    secret =
      :authentication_tokens
      |> Jidoka.Vault.derive_key!()
      |> Base.url_encode64(padding: false)

    {:ok, secret}
  end

  def secret_for(_secret_name, _resource, _opts, _context), do: :error
end
