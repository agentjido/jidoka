defmodule Jidoka.Storage.Credentials do
  @moduledoc false

  alias Jidoka.Storage.Credentials.Store

  @doc "Saves or removes the configured object storage credentials."
  @spec sync(keyword()) :: :ok | {:error, term()}
  def sync(opts \\ []) do
    enabled? =
      Keyword.get(
        opts,
        :enabled,
        Application.get_env(:jidoka, Jidoka.Storage.S3, [])[:enabled] || false
      )

    if enabled?, do: do_sync(Keyword.get(opts, :environment, :jidoka)), else: :ok
  end

  defp do_sync(environment) do
    case environment_credentials(environment) do
      {:ok, credentials, environment_names} ->
        save_credentials(credentials, environment, environment_names)

      :missing ->
        case Store.get() do
          {:ok, nil} -> {:error, :object_store_credentials_missing}
          {:ok, _credential} -> :ok
          {:error, reason} -> {:error, reason}
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp save_credentials(credentials, environment, environment_names) do
    with {:ok, _credential} <-
           Store.put(
             credentials.access_key_id,
             credentials.secret_access_key,
             credentials.session_token
           ) do
      if environment == :standalone, do: Enum.each(environment_names, &System.delete_env/1)
      :ok
    end
  end

  @doc "Reads the configured object storage credentials."
  @spec fetch() ::
          {:ok,
           %{
             access_key_id: String.t(),
             secret_access_key: String.t(),
             session_token: String.t() | nil
           }}
          | {:error, term()}
  def fetch do
    with {:ok, credential} when not is_nil(credential) <- Store.get(),
         {:ok, values} <- Store.values(credential) do
      {:ok, values}
    else
      {:ok, nil} -> {:error, :object_store_credentials_missing}
      {:error, reason} -> {:error, reason}
    end
  end

  defp environment_credentials(:jidoka), do: credential_set("JIDOKA_S3")

  defp environment_credentials(:standalone) do
    case credential_set("JIDOKA_S3") do
      :missing -> credential_set("AWS")
      result -> result
    end
  end

  defp credential_set(prefix) do
    names = [
      "#{prefix}_ACCESS_KEY_ID",
      "#{prefix}_SECRET_ACCESS_KEY",
      "#{prefix}_SESSION_TOKEN"
    ]

    [access_key_id, secret_access_key, session_token] = Enum.map(names, &System.get_env/1)

    case {access_key_id, secret_access_key, session_token} do
      {nil, nil, nil} ->
        :missing

      {access_key_id, secret_access_key, session_token}
      when is_binary(access_key_id) and is_binary(secret_access_key) ->
        consumed_names =
          names
          |> Enum.zip([access_key_id, secret_access_key, session_token])
          |> Enum.flat_map(fn
            {name, value} when is_binary(value) -> [name]
            {_name, nil} -> []
          end)

        {:ok,
         %{
           access_key_id: access_key_id,
           secret_access_key: secret_access_key,
           session_token: session_token
         }, consumed_names}

      _partial ->
        {:error, :object_store_credentials_incomplete}
    end
  end
end
