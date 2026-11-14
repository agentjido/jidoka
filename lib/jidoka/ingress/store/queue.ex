defmodule Jidoka.Ingress.Store.Queue do
  @moduledoc false

  require Ash.Query

  import Jidoka.Ingress.Store.Transaction, only: [halt: 1, transact: 1]

  alias Jidoka.Ingress.{Domain, Inbox, Item, LifecycleEntry}
  alias Jidoka.Ingress.Store.View

  @storage Application.compile_env!(:jidoka, :storage)
  @read_lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @claim_lock if(@storage.target == :server, do: [lock: "FOR UPDATE SKIP LOCKED"], else: [])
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
          {:duplicate, View.item(item, true)}
        else
          current_time = now()

          with {:ok, _inbox} <- update_inbox(inbox, %{last_received_at: current_time}),
               {:ok, _entry} <-
                 lifecycle(item.id, "accepted", nil, :available, nil, %{}) do
            {:created, View.item(item, true)}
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
      {:ok, inbox} -> {:ok, View.inbox(inbox)}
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
      {:ok, items} -> {:ok, Enum.map(items, &View.item(&1, false))}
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
      {:ok, item} -> {:ok, View.item(item, true)}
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
      {:ok, View.inbox(inbox)}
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
  def prepare_deletion(agent_id) when is_binary(agent_id) do
    transact(fn ->
      case locked_inbox(agent_id) do
        {:ok, nil} ->
          %{ready?: true, current_item_id: nil}

        {:ok, %Inbox{} = inbox} ->
          with {:ok, paused} <- update_inbox(inbox, %{status: :paused}) do
            %{
              ready?: is_nil(paused.current_item_id),
              current_item_id: paused.current_item_id
            }
          else
            {:error, _reason} -> halt(@storage_error)
          end

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
    |> case do
      {:ok, readiness} -> {:ok, readiness}
      {:error, reason} -> {:error, reason}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def prepare_deletion(_agent_id), do: {:error, :inbox_not_found}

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
            View.item(updated, true)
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
            View.item(updated, true)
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
    resume? = Keyword.get(opts, :resume?, false)

    transact(fn ->
      case locked_inbox(agent_id) do
        {:ok, %Inbox{status: :paused}} ->
          halt(:inbox_paused)

        {:ok, %Inbox{} = inbox} ->
          with {:ok, inbox} <- reclaim_expired_current(inbox, max_attempts) do
            cond do
              inbox.current_item_id && resume? -> current_claim(inbox)
              inbox.current_item_id -> :busy
              true -> claim_oldest(inbox, lease_ms)
            end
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
  def pending_agent_ids(%DateTime{} = current_time, limit)
      when is_integer(limit) and limit > 0 do
    query =
      Inbox
      |> Ash.Query.filter(
        status == :active and
          exists(
            items,
            state == :claimed or (state == :available and available_at <= ^current_time)
          )
      )
      |> Ash.Query.sort(agent_id: :asc)
      |> Ash.Query.limit(limit)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, inboxes} -> {:ok, Enum.map(inboxes, & &1.agent_id)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def pending_agent_ids(_current_time, _limit),
    do: {:error, :invalid_inbox_pending_query}

  @doc false
  def pending? do
    query =
      Inbox
      |> Ash.Query.filter(status == :active and exists(items, state in [:available, :claimed]))
      |> Ash.Query.limit(1)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, []} -> {:ok, false}
      {:ok, [_inbox]} -> {:ok, true}
      {:error, _error} -> {:error, @storage_error}
    end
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
        View.item(updated, true)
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
        View.item(updated, true)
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
        View.item(updated, true)
      end
    end)
  end

  @doc false
  def list_lifecycle(item_id) when is_binary(item_id) do
    query =
      LifecycleEntry
      |> Ash.Query.filter(item_id == ^item_id)
      |> Ash.Query.sort(inserted_at: :asc, id: :asc)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, entries} -> {:ok, Enum.map(entries, &View.lifecycle/1)}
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
            item: View.item(claimed, true)
          }
        end

      {:error, _error} ->
        halt(@storage_error)
    end
  end

  defp current_claim(%Inbox{current_item_id: item_id} = inbox) do
    with {:ok, %Item{state: :claimed} = item} <- lock_item(item_id),
         true <- item.agent_id == inbox.agent_id,
         true <- is_binary(item.claim_id),
         false <- expired?(item.claimed_until) do
      %{
        claim_id: item.claim_id,
        claimed_until: item.claimed_until,
        item: View.item(item, true)
      }
    else
      _invalid -> halt(@storage_error)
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

  defp normalize_storage({:ok, value}), do: {:ok, value}
  defp normalize_storage({:error, _error}), do: {:error, @storage_error}

  defp expired?(nil), do: true
  defp expired?(datetime), do: DateTime.compare(datetime, now()) != :gt

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:microsecond)
  defp state_string(nil), do: nil
  defp state_string(state) when is_atom(state), do: Atom.to_string(state)
  defp state_string(state), do: state
end
