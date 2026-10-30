defmodule Jidoka.Ingress.Store do
  @moduledoc "Closed Ash persistence boundary for Agent Ingress inboxes."

  require Ash.Query

  alias Jidoka.Ingress.{Credential, Domain, Inbox, Item, LifecycleEntry}

  @storage Application.compile_env!(:jidoka, :storage)
  @resources [Inbox, Item, Credential, LifecycleEntry]
  @read_lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @claim_lock if(@storage.target == :server, do: [lock: "FOR UPDATE SKIP LOCKED"], else: [])
  @transaction_error_key {__MODULE__, :transaction_error}
  @storage_error :inbox_storage_error
  @default_lease_ms 60_000
  @default_max_attempts 5

  @doc false
  def ensure_inbox(agent_id) when is_binary(agent_id) do
    case Ash.get(Inbox, agent_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, %Inbox{} = inbox} -> {:ok, inbox}
      {:ok, nil} -> create_inbox(agent_id)
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def put(agent_id, envelope)
      when is_binary(agent_id) and is_map(envelope) do
    transact(fn ->
      with {:ok, inbox} <- ensure_inbox(agent_id),
           {:ok, {result, item}} <- create_item(agent_id, envelope) do
        if result == :duplicate do
          {:duplicate, public_item(item, true)}
        else
          current_time = now()

          with {:ok, _inbox} <- update_inbox(inbox, %{last_received_at: current_time}),
               {:ok, _entry} <-
                 lifecycle(item.id, "accepted", nil, :available, nil, %{}) do
            {:created, public_item(item, true)}
          end
        end
      else
        {:error, reason} -> halt(reason)
      end
    end)
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def get_inbox(agent_id) when is_binary(agent_id) do
    case Ash.get(Inbox, agent_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> {:error, :inbox_not_found}
      {:ok, inbox} -> {:ok, public_inbox(inbox)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def list_items(agent_id, opts)
      when is_binary(agent_id) and is_list(opts) do
    limit = opts |> Keyword.get(:limit, 50) |> max(1) |> min(200)
    state = Keyword.get(opts, :state)

    query =
      Item
      |> Ash.Query.filter(agent_id == ^agent_id)
      |> Ash.Query.sort(received_at: :desc, id: :desc)
      |> Ash.Query.limit(limit)

    query = if state, do: Ash.Query.filter(query, state == ^state), else: query

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, items} -> {:ok, Enum.map(items, &public_item(&1, false))}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def get_item(item_id) when is_binary(item_id) do
    case Ash.get(Item, item_id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> {:error, :inbox_item_not_found}
      {:ok, item} -> {:ok, public_item(item, true)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def set_status(agent_id, status)
      when is_binary(agent_id) and status in [:active, :paused] do
    with {:ok, inbox} <- ensure_inbox(agent_id),
         {:ok, inbox} <- update_inbox(inbox, %{status: status}) do
      {:ok, public_inbox(inbox)}
    else
      {:error, reason} -> {:error, reason}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def destroy(agent_id) when is_binary(agent_id) do
    transact(fn ->
      case locked_inbox(agent_id) do
        {:ok, %Inbox{} = inbox} ->
          case Ash.destroy(inbox, action: :destroy, domain: Domain, authorize?: false) do
            :ok -> :ok
            {:ok, _inbox} -> :ok
            {:error, _error} -> halt(@storage_error)
          end

        {:ok, nil} ->
          :ok

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def destroy(_agent_id), do: {:error, :inbox_not_found}

  @doc false
  def retry(item_id) when is_binary(item_id) do
    transact(fn ->
      case lock_item(item_id) do
        {:ok, %Item{state: state} = item} when state in [:dead_letter, :discarded] ->
          with {:ok, updated} <-
                 update_item(item, %{
                   state: :available,
                   attempt_count: 0,
                   available_at: now(),
                   claim_id: nil,
                   claimed_until: nil,
                   failure_code: nil,
                   failure_details: %{},
                   completed_at: nil
                 }),
               {:ok, _entry} <- lifecycle(item.id, "retry", state, :available, nil, %{}) do
            public_item(updated, true)
          end

        {:ok, %Item{}} ->
          halt(:inbox_item_not_retryable)

        {:ok, nil} ->
          halt(:inbox_item_not_found)

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def discard(item_id) when is_binary(item_id) do
    transact(fn ->
      case lock_item(item_id) do
        {:ok, %Item{state: :claimed}} ->
          halt(:inbox_item_claimed)

        {:ok, %Item{state: state} = item} when state not in [:completed, :discarded] ->
          with {:ok, updated} <-
                 update_item(item, %{
                   state: :discarded,
                   claim_id: nil,
                   claimed_until: nil,
                   completed_at: now()
                 }),
               {:ok, _entry} <-
                 lifecycle(item.id, "discard", state, :discarded, "manual", %{}) do
            public_item(updated, true)
          end

        {:ok, %Item{}} ->
          halt(:inbox_item_not_discardable)

        {:ok, nil} ->
          halt(:inbox_item_not_found)

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def claim_next(agent_id, opts \\ [])
      when is_binary(agent_id) and is_list(opts) do
    lease_ms = Keyword.get(opts, :lease_ms, @default_lease_ms)
    max_attempts = Keyword.get(opts, :max_attempts, @default_max_attempts)

    transact(fn ->
      case locked_inbox(agent_id) do
        {:ok, %Inbox{status: :paused}} ->
          halt(:inbox_paused)

        {:ok, %Inbox{} = inbox} ->
          with {:ok, inbox} <- reclaim_expired_current(inbox, max_attempts) do
            if inbox.current_item_id, do: :busy, else: claim_oldest(inbox, lease_ms)
          end

        {:ok, nil} ->
          :empty

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
  def complete(claim_id) when is_binary(claim_id) do
    finish_claim(claim_id, fn inbox, item ->
      current_time = now()

      with {:ok, updated} <-
             update_item(item, %{
               state: :completed,
               claim_id: nil,
               claimed_until: nil,
               failure_code: nil,
               failure_details: %{},
               completed_at: current_time
             }),
           {:ok, _inbox} <- clear_inbox_claim(inbox, %{last_delivered_at: current_time}),
           {:ok, _entry} <- lifecycle(item.id, "complete", :claimed, :completed, nil, %{}) do
        public_item(updated, true)
      end
    end)
  end

  @doc false
  def defer(claim_id, reason, details, delay_ms)
      when is_binary(claim_id) and is_binary(reason) and is_map(details) and
             is_integer(delay_ms) and delay_ms >= 0 do
    finish_claim(claim_id, fn inbox, item ->
      with {:ok, updated} <-
             update_item(item, %{
               state: :available,
               available_at: DateTime.add(now(), delay_ms, :millisecond),
               claim_id: nil,
               claimed_until: nil,
               failure_code: reason,
               failure_details: details
             }),
           {:ok, _inbox} <- clear_inbox_claim(inbox),
           {:ok, _entry} <-
             lifecycle(item.id, "defer", :claimed, :available, reason, details) do
        public_item(updated, true)
      end
    end)
  end

  @doc false
  def fail(claim_id, reason, details, opts \\ [])
      when is_binary(claim_id) and is_binary(reason) and is_map(details) and is_list(opts) do
    permanent? = Keyword.get(opts, :permanent, false)
    max_attempts = Keyword.get(opts, :max_attempts, @default_max_attempts)
    delay_ms = Keyword.get(opts, :delay_ms, 1_000)

    finish_claim(claim_id, fn inbox, item ->
      terminal? = permanent? or item.attempt_count >= max_attempts
      next_state = if terminal?, do: :dead_letter, else: :available
      current_time = now()

      with {:ok, updated} <-
             update_item(item, %{
               state: next_state,
               available_at: DateTime.add(current_time, delay_ms, :millisecond),
               claim_id: nil,
               claimed_until: nil,
               failure_code: reason,
               failure_details: details,
               completed_at: if(terminal?, do: current_time, else: nil)
             }),
           {:ok, _inbox} <- clear_inbox_claim(inbox),
           transition = if(terminal?, do: "dead_letter", else: "fail"),
           {:ok, _entry} <-
             lifecycle(item.id, transition, :claimed, next_state, reason, details) do
        public_item(updated, true)
      end
    end)
  end

  @doc false
  def rotate_token(agent_id) when is_binary(agent_id) do
    with {:ok, _inbox} <- ensure_inbox(agent_id) do
      token =
        "jidoka_ingress_" <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

      current_time = now()

      transact(fn ->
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
      end)
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc false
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

  @doc false
  def list_lifecycle(item_id) when is_binary(item_id) do
    query =
      LifecycleEntry
      |> Ash.Query.filter(item_id == ^item_id)
      |> Ash.Query.sort(inserted_at: :asc, id: :asc)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, entries} -> {:ok, Enum.map(entries, &public_lifecycle/1)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  defp create_inbox(agent_id) do
    Inbox
    |> Ash.Changeset.for_create(:create, %{agent_id: agent_id})
    |> Ash.create(
      domain: Domain,
      authorize?: false,
      upsert?: true,
      upsert_fields: [],
      return_skipped_upsert?: true,
      touch_update_defaults?: false
    )
    |> normalize_storage()
  end

  defp create_item(agent_id, envelope) do
    current_time = now()

    attrs = %{
      id: Ecto.UUID.generate(),
      agent_id: agent_id,
      signal_id: envelope["id"],
      signal_source: envelope["source"],
      signal_type: envelope["type"],
      signal_subject: envelope["subject"],
      envelope: envelope,
      state: :available,
      attempt_count: 0,
      available_at: current_time,
      failure_details: %{},
      received_at: current_time
    }

    result =
      Item
      |> Ash.Changeset.for_create(:create, attrs)
      |> Ash.create(
        domain: Domain,
        authorize?: false,
        upsert?: true,
        upsert_identity: :signal_identity,
        upsert_fields: [],
        return_skipped_upsert?: true,
        touch_update_defaults?: false
      )
      |> normalize_storage()

    case result do
      {:ok, item} -> {:ok, {if(item.id == attrs.id, do: :created, else: :duplicate), item}}
      {:error, _reason} = error -> error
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

  defp lock_item(item_id) do
    Ash.get(
      Item,
      item_id,
      [domain: Domain, authorize?: false, not_found_error?: false] ++ @read_lock
    )
  end

  defp locked_claim(claim_id) do
    Item
    |> Ash.Query.filter(claim_id == ^claim_id and state == :claimed)
    |> Ash.Query.limit(1)
    |> Ash.read_one([domain: Domain, authorize?: false] ++ @read_lock)
  end

  defp claim_oldest(inbox, lease_ms) do
    current_time = now()

    query =
      Item
      |> Ash.Query.filter(
        agent_id == ^inbox.agent_id and state == :available and
          available_at <= ^current_time
      )
      |> Ash.Query.sort(received_at: :asc, id: :asc)
      |> Ash.Query.limit(1)

    case Ash.read_one(query, [domain: Domain, authorize?: false] ++ @claim_lock) do
      {:ok, nil} ->
        :empty

      {:ok, %Item{} = item} ->
        claim_id = Ecto.UUID.generate()
        claimed_until = DateTime.add(current_time, lease_ms, :millisecond)

        with {:ok, claimed} <-
               update_item(item, %{
                 state: :claimed,
                 claim_id: claim_id,
                 claimed_until: claimed_until,
                 attempt_count: item.attempt_count + 1
               }),
             {:ok, _inbox} <-
               update_inbox(inbox, %{
                 current_item_id: item.id,
                 lease_expires_at: claimed_until
               }),
             {:ok, _entry} <-
               lifecycle(item.id, "claim", :available, :claimed, nil, %{
                 "claim_id" => claim_id
               }) do
          %{
            claim_id: claim_id,
            claimed_until: claimed_until,
            item: public_item(claimed, true)
          }
        end

      {:error, _error} ->
        halt(@storage_error)
    end
  end

  defp reclaim_expired_current(%Inbox{current_item_id: nil} = inbox, _max_attempts),
    do: {:ok, inbox}

  defp reclaim_expired_current(%Inbox{} = inbox, max_attempts) do
    if expired?(inbox.lease_expires_at) do
      with {:ok, item} <- lock_item(inbox.current_item_id),
           :ok <- reclaim_item(item, max_attempts),
           {:ok, inbox} <- clear_inbox_claim(inbox) do
        {:ok, inbox}
      end
    else
      {:ok, inbox}
    end
  end

  defp reclaim_item(%Item{state: :claimed} = item, max_attempts) do
    terminal? = item.attempt_count >= max_attempts
    next_state = if terminal?, do: :dead_letter, else: :available
    transition = if terminal?, do: "dead_letter", else: "lease_expired"
    current_time = now()

    with {:ok, _item} <-
           update_item(item, %{
             state: next_state,
             claim_id: nil,
             claimed_until: nil,
             available_at: current_time,
             failure_code: "lease_expired",
             completed_at: if(terminal?, do: current_time, else: nil)
           }),
         {:ok, _entry} <-
           lifecycle(item.id, transition, :claimed, next_state, "lease_expired", %{}) do
      :ok
    end
  end

  defp reclaim_item(_item, _max_attempts), do: :ok

  defp finish_claim(claim_id, operation) do
    transact(fn ->
      case find_claim(claim_id) do
        {:ok, %Item{} = observed} ->
          finish_observed_claim(observed, claim_id, operation)

        {:ok, nil} ->
          halt(:stale_inbox_claim)

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
  rescue
    _exception -> {:error, @storage_error}
  end

  defp find_claim(claim_id) do
    Item
    |> Ash.Query.filter(claim_id == ^claim_id and state == :claimed)
    |> Ash.Query.limit(1)
    |> Ash.read_one(domain: Domain, authorize?: false)
  end

  defp finish_observed_claim(observed, claim_id, operation) do
    with {:ok, %Inbox{} = inbox} <- locked_inbox(observed.agent_id),
         {:ok, %Item{} = item} <- locked_claim(claim_id) do
      cond do
        inbox.current_item_id != item.id -> halt(:stale_inbox_claim)
        expired?(item.claimed_until) -> halt(:inbox_claim_expired)
        true -> operation.(inbox, item)
      end
    else
      {:ok, nil} -> halt(:stale_inbox_claim)
      {:error, _error} -> halt(@storage_error)
    end
  end

  defp clear_inbox_claim(inbox, extra \\ %{}) do
    update_inbox(inbox, Map.merge(%{current_item_id: nil, lease_expires_at: nil}, extra))
  end

  defp lifecycle(item_id, transition, from_state, to_state, reason, metadata) do
    attrs = %{
      id: Ecto.UUID.generate(),
      item_id: item_id,
      transition: transition,
      from_state: state_string(from_state),
      to_state: state_string(to_state),
      reason: reason,
      metadata: metadata || %{}
    }

    LifecycleEntry
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp update_inbox(inbox, attrs) do
    inbox
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp update_item(item, attrs) do
    item
    |> Ash.Changeset.for_update(:transition, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp update_credential(credential, attrs) do
    credential
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp public_inbox(inbox) do
    %{
      agent_id: inbox.agent_id,
      id: inbox.agent_id,
      address: "jidoka://agents/#{inbox.agent_id}/ingress",
      status: inbox.status,
      current_item_id: inbox.current_item_id,
      lease_expires_at: inbox.lease_expires_at,
      last_received_at: inbox.last_received_at,
      last_delivered_at: inbox.last_delivered_at,
      inserted_at: inbox.inserted_at,
      updated_at: inbox.updated_at
    }
  end

  defp public_item(item, include_envelope?) do
    value = %{
      id: item.id,
      agent_id: item.agent_id,
      signal_id: item.signal_id,
      signal_source: item.signal_source,
      signal_type: item.signal_type,
      signal_subject: item.signal_subject,
      state: item.state,
      attempt_count: item.attempt_count,
      available_at: item.available_at,
      claim_id: item.claim_id,
      claimed_until: item.claimed_until,
      failure_code: item.failure_code,
      failure_details: item.failure_details,
      received_at: item.received_at,
      completed_at: item.completed_at,
      inserted_at: item.inserted_at,
      updated_at: item.updated_at
    }

    if include_envelope?, do: Map.put(value, :envelope, item.envelope), else: value
  end

  defp public_lifecycle(entry) do
    %{
      id: entry.id,
      item_id: entry.item_id,
      transition: entry.transition,
      from_state: entry.from_state,
      to_state: entry.to_state,
      reason: entry.reason,
      metadata: entry.metadata,
      inserted_at: entry.inserted_at
    }
  end

  defp normalize_storage({:ok, value}), do: {:ok, value}
  defp normalize_storage({:error, _error}), do: {:error, @storage_error}

  defp expired?(nil), do: true
  defp expired?(datetime), do: DateTime.compare(datetime, now()) != :gt

  defp hash_token(token), do: :crypto.hash(:sha256, token)
  defp token_prefix(token), do: String.slice(token, 0, 24)

  defp secure_compare(left, right) when byte_size(left) == byte_size(right),
    do: Plug.Crypto.secure_compare(left, right)

  defp secure_compare(_left, _right), do: false

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:microsecond)
  defp state_string(nil), do: nil
  defp state_string(state) when is_atom(state), do: Atom.to_string(state)
  defp state_string(state), do: state

  defp transact(operation) do
    Process.delete(@transaction_error_key)
    result = Ash.transact(@resources, operation, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _error} when not is_nil(original_error) -> {:error, original_error}
      {:error, _error} -> {:error, @storage_error}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp halt(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end
end
