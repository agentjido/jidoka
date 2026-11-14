defmodule Jidoka.Agents.Schedules do
  @moduledoc """
  Closed Ash storage boundary for durable Agent schedules.

  One row owns one Agent-local Scheduler job. A due occurrence stays in the
  row until a successful direct delivery is acknowledged.
  """

  require Ash.Query

  alias Jido.Plugin.Scheduler, as: JidoScheduler
  alias Jido.Signal
  alias Jidoka.Agents.{Domain, Schedule, ScheduleCoordinator}
  alias Jidoka.Agents.Schedules.RetryPolicy

  @storage Application.compile_env!(:jidoka, :storage)
  @read_lock if(@storage.target == :server, do: [lock: "FOR UPDATE"], else: [])
  @claim_lock if(@storage.target == :server, do: [lock: "FOR UPDATE SKIP LOCKED"], else: [])
  @transaction_error_key {__MODULE__, :transaction_error}
  @storage_error :schedule_storage_error
  @default_lease_ms 60_000

  @doc "Reconciles all recurring Scheduler jobs for one Agent."
  @spec reconcile(String.t(), map(), map(), keyword()) :: :ok | {:error, term()}
  def reconcile(agent_id, context, desired, opts \\ [])

  def reconcile(agent_id, context, desired, opts)
      when is_binary(agent_id) and is_map(context) and is_map(desired) and is_list(opts) do
    with :ok <- validate_cron_state(desired),
         {:ok, prepared} <- prepare_recurring(agent_id, context, desired, opts) do
      transact(fn -> reconcile_locked(agent_id, prepared) end)
      |> unit_result()
      |> wake_coordinator(%{
        operation: :reconcile,
        agent_id: agent_id,
        generations: Enum.map(prepared, & &1.generation)
      })
    end
  end

  def reconcile(_agent_id, _context, _desired, _opts),
    do: {:error, :invalid_schedule_reconciliation}

  @doc "Persists one delayed Scheduler Signal."
  @spec schedule_once(map(), non_neg_integer(), Signal.t(), keyword()) ::
          :ok | {:error, term()}
  def schedule_once(context, delay_ms, signal, opts \\ [])

  def schedule_once(context, delay_ms, %Signal{} = signal, opts)
      when is_map(context) and is_integer(delay_ms) and delay_ms >= 0 and is_list(opts) do
    with {:ok, agent_id} when is_binary(agent_id) <- Map.fetch(context, :agent_id),
         {:ok, scope} <- Map.fetch(context, :scope) do
      current_time = now(opts)
      turn_id = Map.get(context, :turn_id)
      job_id = {:once, turn_id, signal.id, delay_ms}
      job_data = encode_term(job_id)
      job_key = term_key(job_data)

      attrs = %{
        id: schedule_id(agent_id, job_key),
        agent_id: agent_id,
        kind: :once,
        job_key: job_key,
        job_data: job_data,
        scope_data: encode_term(scope),
        cron_expression: nil,
        timezone: "Etc/UTC",
        generation: nil,
        signal: Signal.Codec.to_map(signal),
        misfire_policy: misfire_policy(opts),
        next_occurrence_at: DateTime.add(current_time, delay_ms, :millisecond),
        attempt_count: 0
      }

      transact(fn -> upsert_once(attrs) end)
      |> unit_result()
      |> wake_coordinator(%{operation: :schedule_once, agent_id: agent_id})
    else
      _invalid -> {:error, :invalid_delayed_schedule}
    end
  end

  def schedule_once(_context, _delay_ms, _signal, _opts),
    do: {:error, :invalid_delayed_schedule}

  @doc "Lists due, unleased schedules in deterministic order."
  @spec due(DateTime.t(), pos_integer()) :: {:ok, [map()]} | {:error, term()}
  def due(current_time \\ now(), limit \\ 100)

  def due(%DateTime{} = current_time, limit) when is_integer(limit) and limit > 0 do
    query =
      Schedule
      |> Ash.Query.filter(
        delivery_status == :active and not is_nil(next_occurrence_at) and
          next_occurrence_at <= ^current_time and
          (is_nil(lease_id) or lease_expires_at <= ^current_time)
      )
      |> Ash.Query.sort(next_occurrence_at: :asc, agent_id: :asc, id: :asc)
      |> Ash.Query.limit(limit)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, schedules} -> decode_records(schedules)
      {:error, _error} -> {:error, @storage_error}
    end
  end

  def due(_current_time, _limit), do: {:error, :invalid_schedule_due_query}

  @doc "Returns true when at least one durable schedule exists."
  @spec any?() :: {:ok, boolean()} | {:error, term()}
  def any? do
    Schedule
    |> Ash.Query.limit(1)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, []} -> {:ok, false}
      {:ok, [_schedule]} -> {:ok, true}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  @doc "Returns true when at least one schedule can have a future occurrence."
  @spec pollable?() :: {:ok, boolean()} | {:error, term()}
  def pollable? do
    Schedule
    |> Ash.Query.filter(delivery_status == :active and not is_nil(next_occurrence_at))
    |> Ash.Query.limit(1)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, []} -> {:ok, false}
      {:ok, [_schedule]} -> {:ok, true}
      {:error, _error} -> {:error, @storage_error}
    end
  end

  @doc "Leases one due occurrence."
  @spec lease(String.t(), String.t(), keyword()) ::
          {:ok, map()} | {:error, :schedule_not_due | :schedule_busy | term()}
  def lease(id, owner, opts \\ [])

  def lease(id, owner, opts)
      when is_binary(id) and is_binary(owner) and is_list(opts) do
    current_time = now(opts)
    lease_ms = Keyword.get(opts, :lease_ms, @default_lease_ms)

    transact(fn ->
      case locked_schedule(id, @claim_lock) do
        {:ok, nil} ->
          halt(:schedule_not_found)

        {:ok, schedule} ->
          lease_schedule(schedule, owner, current_time, lease_ms)

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
    |> value_result()
  end

  def lease(_id, _owner, _opts), do: {:error, :invalid_schedule_lease}

  @doc "Confirms that a leased occurrence still belongs to the current generation."
  @spec validate_lease(map()) :: :ok | {:error, :stale_schedule_lease | term()}
  def validate_lease(lease) when is_map(lease) do
    case Ash.get(Schedule, lease.id,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, schedule} ->
        if matching_lease?(schedule, lease), do: :ok, else: {:error, :stale_schedule_lease}

      {:error, _error} ->
        {:error, @storage_error}
    end
  end

  def validate_lease(_lease), do: {:error, :stale_schedule_lease}

  @doc "Acknowledges one successfully delivered occurrence."
  @spec acknowledge(map(), String.t(), keyword()) :: :ok | {:error, term()}
  def acknowledge(lease, occurrence_id, opts \\ [])

  def acknowledge(lease, occurrence_id, opts)
      when is_map(lease) and is_binary(occurrence_id) and is_list(opts) do
    current_time = now(opts)

    transact(fn ->
      case locked_schedule(lease.id, @read_lock) do
        {:ok, schedule} when not is_nil(schedule) ->
          acknowledge_locked(schedule, lease, occurrence_id, current_time)

        {:ok, nil} ->
          halt(:stale_schedule_lease)

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
    |> unit_result()
  end

  def acknowledge(_lease, _occurrence_id, _opts), do: {:error, :stale_schedule_lease}

  @doc "Releases one failed occurrence without advancing it."
  @spec release(map()) :: :ok | {:error, term()}
  def release(lease) when is_map(lease) do
    transact(fn ->
      case locked_schedule(lease.id, @read_lock) do
        {:ok, schedule} when not is_nil(schedule) ->
          if matching_lease?(schedule, lease) do
            schedule
            |> update_schedule(%{lease_id: nil, lease_owner: nil, lease_expires_at: nil})
            |> case do
              {:ok, _schedule} -> :ok
              {:error, reason} -> halt(reason)
            end
          else
            :ok
          end

        {:ok, nil} ->
          :ok

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
    |> unit_result()
  end

  def release(_lease), do: {:error, :stale_schedule_lease}

  @doc "Releases failed work with bounded exponential retry delay."
  @spec fail(map(), term(), keyword()) :: :ok | {:error, term()}
  def fail(lease, reason, opts \\ [])

  def fail(lease, reason, opts) when is_map(lease) and is_list(opts) do
    current_time = now(opts)

    with {:ok, retry} <- RetryPolicy.config(opts) do
      transact(fn ->
        case locked_schedule(lease.id, @read_lock) do
          {:ok, schedule} when not is_nil(schedule) ->
            fail_locked(schedule, lease, reason, current_time, retry)

          {:ok, nil} ->
            halt(:stale_schedule_lease)

          {:error, _error} ->
            halt(@storage_error)
        end
      end)
      |> unit_result()
    end
  end

  def fail(_lease, _reason, _opts), do: {:error, :stale_schedule_lease}

  @doc "Makes one terminal failed schedule due again."
  @spec retry_failed(String.t(), keyword()) :: :ok | {:error, term()}
  def retry_failed(id, opts \\ [])

  def retry_failed(id, opts) when is_binary(id) and is_list(opts) do
    current_time = now(opts)

    transact(fn ->
      case locked_schedule(id, @read_lock) do
        {:ok, %{delivery_status: :failed} = schedule} ->
          schedule
          |> update_schedule(%{
            delivery_status: :active,
            next_occurrence_at: current_time,
            lease_id: nil,
            lease_owner: nil,
            lease_expires_at: nil,
            attempt_count: 0,
            last_failure_code: nil,
            last_failed_at: nil
          })
          |> case do
            {:ok, _schedule} -> :ok
            {:error, reason} -> halt(reason)
          end

        {:ok, nil} ->
          halt(:schedule_not_found)

        {:ok, _schedule} ->
          halt(:schedule_not_failed)

        {:error, _error} ->
          halt(@storage_error)
      end
    end)
    |> unit_result()
    |> wake_coordinator(%{operation: :retry_failed, schedule_id: id})
  end

  def retry_failed(_id, _opts), do: {:error, :schedule_not_found}

  @doc "Applies one Agent enable misfire policy."
  @spec apply_misfire(String.t(), :fire_once | :skip, keyword()) :: :ok | {:error, term()}
  def apply_misfire(agent_id, policy, opts \\ [])

  def apply_misfire(agent_id, policy, opts)
      when is_binary(agent_id) and policy in [:fire_once, :skip] and is_list(opts) do
    current_time = now(opts)

    transact(fn ->
      with {:ok, schedules} <- locked_agent_schedules(agent_id) do
        Enum.reduce_while(schedules, :ok, fn schedule, :ok ->
          case apply_schedule_misfire(schedule, policy, current_time) do
            :ok -> {:cont, :ok}
            {:error, reason} -> {:halt, halt(reason)}
          end
        end)
      else
        {:error, _error} -> halt(@storage_error)
      end
    end)
    |> unit_result()
  end

  def apply_misfire(_agent_id, _policy, _opts), do: {:error, :invalid_misfire_policy}

  @doc "Lists one Agent's durable schedules."
  @spec list(String.t()) :: {:ok, [map()]} | {:error, term()}
  def list(agent_id) when is_binary(agent_id) do
    query =
      Schedule
      |> Ash.Query.filter(agent_id == ^agent_id)
      |> Ash.Query.sort(job_key: :asc)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, schedules} -> decode_records(schedules)
      {:error, _error} -> {:error, @storage_error}
    end
  end

  def list(_agent_id), do: {:error, :agent_not_found}

  defp prepare_recurring(agent_id, context, desired, opts) do
    with {:ok, scope} <- Map.fetch(context, :scope) do
      current_time = now(opts)
      scope_data = encode_term(scope)
      policy = misfire_policy(opts)

      schedules =
        Enum.map(desired, fn {job_id, spec} ->
          job_data = encode_term(job_id)
          job_key = term_key(job_data)

          %{
            id: schedule_id(agent_id, job_key),
            agent_id: agent_id,
            kind: :cron,
            job_key: job_key,
            job_data: job_data,
            scope_data: scope_data,
            cron_expression: Map.fetch!(spec, :cron_expression),
            timezone: Map.fetch!(spec, :timezone),
            generation: Map.get(spec, :generation),
            signal: Signal.Codec.to_map(Map.fetch!(spec, :message)),
            misfire_policy: policy,
            next_occurrence_at: next_occurrence(spec, current_time),
            attempt_count: 0
          }
        end)

      {:ok, schedules}
    else
      :error -> {:error, :invalid_schedule_reconciliation}
    end
  end

  defp reconcile_locked(agent_id, prepared) do
    with {:ok, current} <- locked_agent_schedules(agent_id),
         desired_ids = MapSet.new(prepared, & &1.id),
         :ok <- remove_missing(current, desired_ids),
         :ok <- put_prepared(current, prepared) do
      :ok
    else
      {:error, reason} -> halt(reason)
    end
  end

  defp remove_missing(current, desired_ids) do
    current
    |> Enum.filter(&(&1.kind == :cron))
    |> Enum.reject(&MapSet.member?(desired_ids, &1.id))
    |> Enum.reduce_while(:ok, fn schedule, :ok ->
      case Ash.destroy(schedule, domain: Domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:ok, _schedule} -> {:cont, :ok}
        {:error, _error} -> {:halt, {:error, @storage_error}}
      end
    end)
  end

  defp put_prepared(current, prepared) do
    by_id = Map.new(current, &{&1.id, &1})

    Enum.reduce_while(prepared, :ok, fn attrs, :ok ->
      result =
        case Map.fetch(by_id, attrs.id) do
          :error -> create_schedule(attrs)
          {:ok, schedule} -> reconcile_schedule(schedule, attrs)
        end

      case result do
        {:ok, _schedule} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp reconcile_schedule(schedule, attrs) do
    if same_definition?(schedule, attrs) do
      if schedule.misfire_policy == attrs.misfire_policy,
        do: {:ok, schedule},
        else: update_schedule(schedule, %{misfire_policy: attrs.misfire_policy})
    else
      attrs =
        attrs
        |> Map.drop([:id, :agent_id, :job_key])
        |> Map.merge(%{
          delivery_status: :active,
          lease_id: nil,
          lease_owner: nil,
          lease_expires_at: nil,
          last_failure_code: nil,
          last_failed_at: nil
        })

      update_schedule(schedule, attrs)
    end
  end

  defp same_definition?(schedule, attrs) do
    Enum.all?(
      [
        :kind,
        :job_data,
        :scope_data,
        :cron_expression,
        :timezone,
        :generation,
        :signal
      ],
      &(Map.get(schedule, &1) === Map.get(attrs, &1))
    )
  end

  defp upsert_once(attrs) do
    case locked_schedule(attrs.id, @read_lock) do
      {:ok, nil} ->
        case create_schedule(attrs) do
          {:ok, _schedule} -> :ok
          {:error, reason} -> halt(reason)
        end

      {:ok, _schedule} ->
        :ok

      {:error, _error} ->
        halt(@storage_error)
    end
  end

  defp lease_schedule(schedule, owner, current_time, lease_ms) do
    cond do
      is_nil(schedule.next_occurrence_at) or
          DateTime.compare(schedule.next_occurrence_at, current_time) == :gt ->
        halt(:schedule_not_due)

      not is_nil(schedule.lease_id) and
          not expired?(schedule.lease_expires_at, current_time) ->
        halt(:schedule_busy)

      not is_integer(lease_ms) or lease_ms <= 0 ->
        halt(:invalid_schedule_lease)

      true ->
        lease_id = Ecto.UUID.generate()

        case update_schedule(schedule, %{
               lease_id: lease_id,
               lease_owner: owner,
               lease_expires_at: DateTime.add(current_time, lease_ms, :millisecond),
               attempt_count: schedule.attempt_count + 1
             }) do
          {:ok, leased} ->
            case decode_record(leased) do
              {:ok, value} -> value
              {:error, reason} -> halt(reason)
            end

          {:error, reason} ->
            halt(reason)
        end
    end
  end

  defp acknowledge_locked(schedule, lease, occurrence_id, current_time) do
    if matching_lease?(schedule, lease) do
      case schedule.kind do
        :once ->
          case Ash.destroy(schedule, domain: Domain, authorize?: false) do
            :ok -> :ok
            {:ok, _schedule} -> :ok
            {:error, _error} -> halt(@storage_error)
          end

        :cron ->
          next = next_after_ack(schedule, current_time)

          schedule
          |> update_schedule(%{
            delivery_status: :active,
            next_occurrence_at: next,
            lease_id: nil,
            lease_owner: nil,
            lease_expires_at: nil,
            attempt_count: 0,
            last_occurrence_id: occurrence_id,
            last_scheduled_at: schedule.next_occurrence_at,
            last_delivered_at: current_time,
            last_failure_code: nil,
            last_failed_at: nil
          })
          |> case do
            {:ok, _schedule} -> :ok
            {:error, reason} -> halt(reason)
          end
      end
    else
      halt(:stale_schedule_lease)
    end
  end

  defp fail_locked(schedule, lease, reason, current_time, retry) do
    if matching_lease?(schedule, lease) do
      terminal? = schedule.attempt_count >= retry.max_attempts

      next_occurrence_at =
        if terminal?,
          do: nil,
          else:
            DateTime.add(
              current_time,
              RetryPolicy.delay(schedule.attempt_count, retry),
              :millisecond
            )

      schedule
      |> update_schedule(%{
        delivery_status: if(terminal?, do: :failed, else: :active),
        next_occurrence_at: next_occurrence_at,
        lease_id: nil,
        lease_owner: nil,
        lease_expires_at: nil,
        last_failure_code: failure_code(reason),
        last_failed_at: current_time
      })
      |> case do
        {:ok, _schedule} -> :ok
        {:error, reason} -> halt(reason)
      end
    else
      halt(:stale_schedule_lease)
    end
  end

  defp apply_schedule_misfire(schedule, policy, current_time) do
    due? =
      not is_nil(schedule.next_occurrence_at) and
        DateTime.compare(schedule.next_occurrence_at, current_time) != :gt

    next =
      if due? and policy == :skip and schedule.kind == :cron,
        do: next_occurrence(schedule, current_time),
        else: schedule.next_occurrence_at

    schedule
    |> update_schedule(%{
      misfire_policy: policy,
      next_occurrence_at: next,
      lease_id: nil,
      lease_owner: nil,
      lease_expires_at: nil
    })
    |> case do
      {:ok, _schedule} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp next_after_ack(schedule, current_time) do
    boundary =
      case schedule.misfire_policy do
        :fire_once -> latest(schedule.next_occurrence_at, current_time)
        :skip -> current_time
      end

    next_occurrence(schedule, boundary)
  end

  defp next_occurrence(%{cron_expression: expression, timezone: timezone}, after_time) do
    case JidoScheduler.next_occurrence(expression, timezone, after_time) do
      {:ok, next} -> DateTime.truncate(next, :microsecond)
      {:error, _reason} -> nil
    end
  end

  defp locked_agent_schedules(agent_id) do
    Schedule
    |> Ash.Query.filter(agent_id == ^agent_id)
    |> Ash.Query.sort(:id)
    |> Ash.read([domain: Domain, authorize?: false] ++ @read_lock)
  end

  defp locked_schedule(id, lock) do
    Ash.get(
      Schedule,
      id,
      [domain: Domain, authorize?: false, not_found_error?: false] ++ lock
    )
  end

  defp create_schedule(attrs) do
    Schedule
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp update_schedule(schedule, attrs) do
    schedule
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
    |> normalize_storage()
  end

  defp decode_records(records) do
    records
    |> Enum.reduce_while({:ok, []}, fn record, {:ok, values} ->
      case decode_record(record) do
        {:ok, value} -> {:cont, {:ok, [value | values]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      {:error, _reason} = error -> error
    end
  end

  defp decode_record(schedule) do
    with {:ok, job_id} <- decode_term(schedule.job_data),
         {:ok, scope} <- decode_term(schedule.scope_data),
         {:ok, signal} <- Signal.Codec.from_map(schedule.signal) do
      {:ok,
       %{
         id: schedule.id,
         agent_id: schedule.agent_id,
         kind: schedule.kind,
         job_key: schedule.job_key,
         job_id: job_id,
         scope: scope,
         cron_expression: schedule.cron_expression,
         timezone: schedule.timezone,
         generation: schedule.generation,
         signal: signal,
         misfire_policy: schedule.misfire_policy,
         delivery_status: schedule.delivery_status,
         next_occurrence_at: schedule.next_occurrence_at,
         lease_id: schedule.lease_id,
         lease_owner: schedule.lease_owner,
         lease_expires_at: schedule.lease_expires_at,
         attempt_count: schedule.attempt_count,
         last_occurrence_id: schedule.last_occurrence_id,
         last_scheduled_at: schedule.last_scheduled_at,
         last_delivered_at: schedule.last_delivered_at,
         last_failure_code: schedule.last_failure_code,
         last_failed_at: schedule.last_failed_at,
         inserted_at: schedule.inserted_at,
         updated_at: schedule.updated_at
       }}
    else
      _error -> {:error, @storage_error}
    end
  end

  defp matching_lease?(nil, _lease), do: false

  defp matching_lease?(schedule, lease) do
    schedule.id == lease.id and schedule.lease_id == lease.lease_id and
      schedule.generation == lease.generation and
      schedule.next_occurrence_at == lease.next_occurrence_at
  end

  defp normalize_storage({:ok, value}), do: {:ok, value}
  defp normalize_storage({:error, _error}), do: {:error, @storage_error}

  defp encode_term(value),
    do: :erlang.term_to_binary(value, [:deterministic, {:minor_version, 2}])

  defp decode_term(value) when is_binary(value) do
    {:ok, :erlang.binary_to_term(value, [:safe])}
  rescue
    _exception -> {:error, :invalid_schedule_term}
  end

  defp term_key(bytes),
    do: :sha256 |> :crypto.hash(bytes) |> Base.url_encode64(padding: false)

  defp schedule_id(agent_id, job_key), do: "schedule_#{agent_id}_#{job_key}"

  defp misfire_policy(opts) do
    Keyword.get_lazy(opts, :misfire_policy, fn ->
      :jidoka
      |> Application.get_env(__MODULE__, [])
      |> Keyword.get(:misfire_policy, :fire_once)
    end)
  end

  defp expired?(nil, _current_time), do: true
  defp expired?(time, current_time), do: DateTime.compare(time, current_time) != :gt
  defp latest(left, right), do: if(DateTime.compare(left, right) == :gt, do: left, else: right)

  defp failure_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp failure_code({reason, _details}) when is_atom(reason), do: Atom.to_string(reason)
  defp failure_code(%_exception{}), do: "exception"
  defp failure_code(_reason), do: "schedule_delivery_failed"

  defp now(opts \\ []) do
    opts
    |> Keyword.get(:now, DateTime.utc_now())
    |> DateTime.truncate(:microsecond)
  end

  defp transact(operation) do
    Process.delete(@transaction_error_key)
    result = Ash.transact([Schedule], operation, timeout: 15_000)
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

  defp unit_result({:ok, :ok}), do: :ok
  defp unit_result({:error, reason}), do: {:error, reason}
  defp unit_result(_other), do: {:error, @storage_error}

  defp value_result({:ok, value}) when is_map(value), do: {:ok, value}
  defp value_result({:error, reason}), do: {:error, reason}
  defp value_result(_other), do: {:error, @storage_error}

  defp wake_coordinator(:ok, metadata) do
    :telemetry.execute(
      [:jidoka, :agents, :schedule, :changed],
      %{count: 1},
      metadata
    )

    ScheduleCoordinator.wake()
    :ok
  end

  defp wake_coordinator({:error, _reason} = error, _metadata), do: error

  defp validate_cron_state(desired) do
    {:scheduler, schema} = JidoScheduler.state_spec([])

    case Jido.Joi.validate(schema, %{cron: desired}) do
      :ok -> :ok
      {:error, errors} -> {:error, {:invalid_schedule_state, errors}}
    end
  end
end
