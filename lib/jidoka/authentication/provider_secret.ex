defmodule Jidoka.Authentication.ProviderSecret do
  @moduledoc false
  use AshAuthentication.Secret

  @impl true
  def secret_for([:authentication, :strategies, provider, key], _resource, _opts, _context) do
    case get_in(Application.get_env(:jidoka, :auth_providers, %{}), [provider, key]) do
      value when is_binary(value) and value != "" -> {:ok, value}
      _other -> :error
    end
  end

  def secret_for(_path, _resource, _opts, _context), do: :error
end
