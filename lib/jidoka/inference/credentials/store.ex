defmodule Jidoka.Inference.Credentials.Store do
  @moduledoc "Closed persistence boundary for encrypted provider credentials."

  alias Jidoka.Inference.Credentials.{Domain, ProviderCredential}

  @doc "Lists stored provider credential records."
  @spec list() :: {:ok, [ProviderCredential.t()]} | {:error, term()}
  def list do
    Ash.read(ProviderCredential, domain: Domain, authorize?: false)
  end

  @doc "Gets the stored credential record for a provider."
  @spec get(atom()) :: {:ok, ProviderCredential.t() | nil} | {:error, term()}
  def get(provider) do
    Ash.get(ProviderCredential, provider,
      domain: Domain,
      authorize?: false,
      not_found_error?: false
    )
  end

  @doc "Writes a provider API key to encrypted storage."
  @spec put(atom(), String.t()) :: {:ok, ProviderCredential.t()} | {:error, term()}
  def put(provider, api_key) do
    ProviderCredential
    |> Ash.Changeset.for_create(:put, %{provider: provider, api_key: api_key})
    |> Ash.create(domain: Domain, authorize?: false)
  end

  @doc "Deletes the stored credential for a provider."
  @spec delete(atom()) :: :ok | {:error, term()}
  def delete(provider) do
    case get(provider) do
      {:ok, nil} -> :ok
      {:ok, credential} -> Ash.destroy(credential, domain: Domain, authorize?: false)
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Gets a stored provider API key."
  @spec api_key(ProviderCredential.t()) :: {:ok, String.t()} | {:error, term()}
  def api_key(%ProviderCredential{} = credential) do
    with {:ok, credential} <- Ash.load(credential, :api_key, domain: Domain) do
      {:ok, credential.api_key}
    end
  end
end
