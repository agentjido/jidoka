defmodule Jidoka.Storage.Credentials do
  @moduledoc "The encrypted credential boundary for storage services."

  alias Jidoka.Storage.Credentials.Store

  @environment_names [
    "JIDOKA_S3_ACCESS_KEY_ID",
    "JIDOKA_S3_SECRET_ACCESS_KEY",
    "JIDOKA_S3_SESSION_TOKEN",
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "AWS_SESSION_TOKEN"
  ]

  @spec sync(keyword()) :: :ok | {:error, term()}
  def sync(opts \\ []) do
    enabled? =
      Keyword.get(
        opts,
        :enabled,
        Application.get_env(:jidoka, Jidoka.Storage.S3, [])[:enabled] || false
      )

    if enabled?, do: do_sync(), else: :ok
  end

  defp do_sync do
    case environment_credentials() do
      {:ok, credentials} ->
        with {:ok, _credential} <-
               Store.put(
                 credentials.access_key_id,
                 credentials.secret_access_key,
                 credentials.session_token
               ) do
          Enum.each(@environment_names, &System.delete_env/1)
          :ok
        end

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

  defp environment_credentials do
    access_key_id =
      System.get_env("JIDOKA_S3_ACCESS_KEY_ID") || System.get_env("AWS_ACCESS_KEY_ID")

    secret_access_key =
      System.get_env("JIDOKA_S3_SECRET_ACCESS_KEY") || System.get_env("AWS_SECRET_ACCESS_KEY")

    session_token =
      System.get_env("JIDOKA_S3_SESSION_TOKEN") || System.get_env("AWS_SESSION_TOKEN")

    case {access_key_id, secret_access_key, session_token} do
      {nil, nil, nil} ->
        :missing

      {access_key_id, secret_access_key, session_token}
      when is_binary(access_key_id) and is_binary(secret_access_key) ->
        {:ok,
         %{
           access_key_id: access_key_id,
           secret_access_key: secret_access_key,
           session_token: session_token
         }}

      _partial ->
        {:error, :object_store_credentials_incomplete}
    end
  end
end
