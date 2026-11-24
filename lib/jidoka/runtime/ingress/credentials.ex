defmodule Jidoka.Runtime.Ingress.Credentials do
  @moduledoc false

  require Ash.Query

  import Jidoka.Runtime.Ingress.Transaction, only: [halt: 1, transact: 1]

  alias Jidoka.Runtime.Ingress.{Credential, Domain, Inbox}
  alias Jidoka.Runtime.Store

  @storage Application.compile_env!(:jidoka, :storage)
  @read_lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @storage_error :inbox_storage_error

  def rotate_token(agent_id) when is_binary(agent_id) do
    with {:ok, _inbox} <- Store.ensure_inbox(agent_id) do
      token =
        "jidoka_ingress_" <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      current_time = now()

      transact(fn -> rotate_in_transaction(agent_id, token, current_time) end)
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def authenticate(agent_id, token)
      when is_binary(agent_id) and is_binary(token) do
    token_hash = hash_token(token)

    query =
      Credential
      |> Ash.Query.filter(
        agent_id == ^agent_id and token_prefix == ^token_prefix(token) and
          is_nil(revoked_at)
      )
      |> Ash.Query.limit(5)

    with {:ok, credentials} <- Ash.read(query, domain: Domain, authorize?: false),
         %Credential{} = credential <-
           Enum.find(credentials, &secure_compare(&1.token_hash, token_hash)),
         {:ok, _credential} <- update_credential(credential, %{last_used_at: now()}) do
      :ok
    else
      _result -> {:error, :invalid_inbox_token}
    end
  rescue
    _exception -> {:error, :invalid_inbox_token}
  end

  def authenticate(_agent_id, _token), do: {:error, :invalid_inbox_token}

  defp rotate_in_transaction(agent_id, token, current_time) do
    with {:ok, %Inbox{}} <- locked_inbox(agent_id),
         {:ok, credentials} <- active_credentials(agent_id),
         :ok <- revoke_credentials(credentials, current_time),
         {:ok, credential} <-
           create_credential(%{
             id: Ecto.UUID.generate(),
             agent_id: agent_id,
             token_hash: hash_token(token),
             token_prefix: token_prefix(token)
           }) do
      %{token: token, token_prefix: credential.token_prefix}
    else
      {:error, reason} -> halt(reason)
    end
  end

  defp create_credential(attrs) do
    Credential
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp active_credentials(agent_id) do
    Credential
    |> Ash.Query.filter(agent_id == ^agent_id and is_nil(revoked_at))
    |> Ash.read([domain: Domain, authorize?: false] ++ @read_lock)
    |> normalize_storage()
  end

  defp revoke_credentials(credentials, current_time) do
    Enum.reduce_while(credentials, :ok, fn credential, :ok ->
      case update_credential(credential, %{revoked_at: current_time}) do
        {:ok, _credential} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp locked_inbox(agent_id) do
    Ash.get(
      Inbox,
      agent_id,
      [domain: Domain, authorize?: false, not_found_error?: false] ++ @read_lock
    )
  end

  defp update_credential(credential, attrs) do
    credential
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp normalize_storage({:ok, value}), do: {:ok, value}
  defp normalize_storage({:error, _error}), do: {:error, @storage_error}

  defp hash_token(token), do: :crypto.hash(:sha256, token)
  defp token_prefix(token), do: String.slice(token, 0, 24)

  defp secure_compare(left, right) when byte_size(left) == byte_size(right),
    do: Plug.Crypto.secure_compare(left, right)

  defp secure_compare(_left, _right), do: false

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:microsecond)
end
