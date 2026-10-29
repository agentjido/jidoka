defmodule Jidoka.Inference.Credentials.Store do
  @moduledoc "Closed persistence boundary for encrypted provider credentials."

  alias Jidoka.Inference.Credentials.{Domain, ProviderCredential}

  @spec list() :: {:ok, [ProviderCredential.t()]} | {:error, term()}
  def list do
    Ash.read(ProviderCredential, domain: Domain, authorize?: false)
  end

  @spec get(atom()) :: {:ok, ProviderCredential.t() | nil} | {:error, term()}
  def get(provider) do
    Ash.get(ProviderCredential, provider,
      domain: Domain,
      authorize?: false,
      not_found_error?: false
    )
  end

  @spec put(atom(), String.t()) :: {:ok, ProviderCredential.t()} | {:error, term()}
  def put(provider, api_key) do
    case get(provider) do
      {:ok, nil} ->
        ProviderCredential
        |> Ash.Changeset.for_create(:create, %{provider: provider, api_key: api_key})
        |> Ash.create(domain: Domain, authorize?: false)

      {:ok, credential} ->
        credential
        |> Ash.Changeset.for_update(:replace, %{api_key: api_key})
        |> Ash.update(domain: Domain, authorize?: false)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec delete(atom()) :: :ok | {:error, term()}
  def delete(provider) do
    case get(provider) do
      {:ok, nil} -> :ok
      {:ok, credential} -> Ash.destroy(credential, domain: Domain, authorize?: false)
      {:error, reason} -> {:error, reason}
    end
  end

  @spec api_key(ProviderCredential.t()) :: {:ok, String.t()} | {:error, term()}
  def api_key(%ProviderCredential{} = credential) do
    with {:ok, credential} <- Ash.load(credential, :api_key, domain: Domain) do
      {:ok, credential.api_key}
    end
  end
end
