defmodule Jidoka.Storage.Credentials.Store do
  @moduledoc false

  alias Jidoka.Storage.Credentials.{Credential, Domain}

  @name :object_store

  @doc "Reads the stored object storage credential record."
  @spec get() :: {:ok, Credential.t() | nil} | {:error, term()}
  def get do
    Ash.get(Credential, @name,
      domain: Domain,
      authorize?: false,
      not_found_error?: false
    )
  end

  @doc "Writes encrypted object storage credentials."
  @spec put(String.t(), String.t(), String.t() | nil) ::
          {:ok, Credential.t()} | {:error, term()}
  def put(access_key_id, secret_access_key, session_token) do
    Credential
    |> Ash.Changeset.for_create(:put, %{
      name: @name,
      access_key_id: access_key_id,
      secret_access_key: secret_access_key,
      session_token: session_token
    })
    |> Ash.create(domain: Domain, authorize?: false)
  end

  @doc "Gets the connection values from a stored credential."
  @spec values(Credential.t()) ::
          {:ok,
           %{
             access_key_id: String.t(),
             secret_access_key: String.t(),
             session_token: String.t() | nil
           }}
          | {:error, term()}
  def values(%Credential{} = credential) do
    with {:ok, credential} <-
           Ash.load(credential, [:access_key_id, :secret_access_key, :session_token],
             domain: Domain
           ) do
      {:ok,
       %{
         access_key_id: credential.access_key_id,
         secret_access_key: credential.secret_access_key,
         session_token: credential.session_token
       }}
    end
  end
end
