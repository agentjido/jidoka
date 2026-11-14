defmodule Jidoka.Agents.ScheduleDispatcher do
  @moduledoc """
  Connects `Jido.Plugin.Scheduler` to Jidoka durable schedule storage and direct
  Agent delivery.

  Delivery is at least once. A lease retry uses the same logical occurrence ID,
  so an Action that produces an external effect can use that ID as its
  idempotency key. The schedule is acknowledged only after Agent delivery
  succeeds.
  """

  @behaviour Jido.Plugin.Scheduler.DeliveryAdapter

  alias Jido.Agent
  alias Jido.Plugin.Scheduler, as: JidoScheduler
  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Agents.{DerivedAgent, Schedules}

  @impl true
  def reconcile(%{agent_id: agent_id} = context, desired) do
    Schedules.reconcile(agent_id, context, desired)
  end

  @impl true
  def schedule(context, delay_ms, %Signal{} = signal) do
    Schedules.schedule_once(context, delay_ms, signal)
  end

  @doc "Delivers and then acknowledges one leased occurrence."
  @spec dispatch(map(), keyword()) ::
          {:ok, :delivered | :stale | :disabled} | {:error, term()}
  def dispatch(lease, opts \\ [])

  def dispatch(lease, opts) when is_map(lease) and is_list(opts) do
    with :ok <- Schedules.validate_lease(lease),
         :ok <- enabled(lease.agent_id),
         {:ok, signal, occurrence_id} <- occurrence_signal(lease),
         result <- Agents.deliver(lease.agent_id, signal, delivery_options(opts)),
         :ok <- delivered(result) do
      case Schedules.acknowledge(lease, occurrence_id, schedule_options(opts)) do
        :ok -> {:ok, :delivered}
        {:error, :stale_schedule_lease} -> {:ok, :stale}
        {:error, reason} -> {:error, reason}
      end
    else
      {:skip, :disabled} ->
        with :ok <- Schedules.release(lease), do: {:ok, :disabled}

      {:error, :stale_schedule_lease} ->
        {:ok, :stale}

      {:error, reason} ->
        case Schedules.fail(lease, reason, schedule_options(opts)) do
          :ok -> {:error, reason}
          {:error, retry_reason} -> {:error, {:schedule_retry_failed, reason, retry_reason}}
        end
    end
  end

  def dispatch(_lease, _opts), do: {:error, :invalid_schedule_lease}

  @doc false
  @spec occurrence_signal(map()) :: {:ok, Signal.t(), String.t()} | {:error, term()}
  def occurrence_signal(%{kind: :cron} = lease) do
    with {:ok, signal} <-
           JidoScheduler.occurrence_signal(
             lease.signal,
             lease.scope,
             lease.job_id,
             lease.generation,
             lease.next_occurrence_at
           ),
         {:ok, occurrence} <- JidoScheduler.Occurrence.from_signal(signal) do
      {:ok, signal, occurrence.id}
    end
  end

  def occurrence_signal(%{kind: :once, signal: %Signal{} = signal} = lease) do
    {:ok, signal, internal_occurrence_id(lease)}
  end

  def occurrence_signal(_lease), do: {:error, :invalid_schedule_occurrence}

  @doc false
  @spec reconcile_definition(DerivedAgent.t(), atom()) :: :ok | {:error, term()}
  def reconcile_definition(%DerivedAgent{} = agent, jido \\ Jidoka.Jido) do
    with {:ok, instance} <- Agent.instantiate(agent.jido_definition, id: agent.id) do
      desired = get_in(instance.state, [:scheduler, :cron]) || %{}

      reconcile(
        %{
          agent_id: agent.id,
          jido: jido,
          partition: nil,
          scope: {jido, agent.id, nil},
          state_version: 0,
          turn_id: nil
        },
        desired
      )
    end
  end

  defp enabled(agent_id) do
    case Agents.agent_status(agent_id) do
      :ready -> :ok
      :disabled -> {:skip, :disabled}
      :pending -> {:skip, :disabled}
      :not_found -> {:skip, :disabled}
      {:error, reason} -> {:error, reason}
    end
  end

  defp delivered({:error, reason}), do: {:error, reason}
  defp delivered(_result), do: :ok

  defp internal_occurrence_id(lease) do
    bytes =
      :erlang.term_to_binary(
        {:jidoka_schedule_occurrence, 1, lease.id, lease.generation,
         DateTime.to_unix(lease.next_occurrence_at, :microsecond)},
        [:deterministic, {:minor_version, 2}]
      )

    "jidoka_occ_" <> Base.url_encode64(:crypto.hash(:sha256, bytes), padding: false)
  end

  defp delivery_options(opts),
    do: Keyword.take(opts, [:jido, :timeout, :on_step, :context])

  defp schedule_options(opts), do: Keyword.take(opts, [:now])
end
