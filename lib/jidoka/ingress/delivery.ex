defmodule Jidoka.Ingress.Delivery do
  @moduledoc false

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Agents.Operation
  alias Jidoka.Ingress.Store

  @default_operation_timeout 55_000
  @default_operation_poll_interval 25
  @default_retry_delay 1_000

  @doc false
  @spec dispatch(map(), keyword()) ::
          {:ok, :delivered | :dead_letter | :deferred | :stale} | {:error, term()}
  def dispatch(claim, opts \\ [])

  def dispatch(
        %{
          claim_id: claim_id,
          item: %{id: item_id, agent_id: agent_id, envelope: envelope}
        } = claim,
        opts
      )
      when is_binary(claim_id) and is_binary(item_id) and is_binary(agent_id) and
             is_map(envelope) and is_list(opts) do
    case Signal.Codec.from_map(envelope) do
      {:ok, signal} -> dispatch_signal(claim, signal, opts)
      {:error, _reason} -> dead_letter(claim, "invalid_signal", %{})
    end
  rescue
    exception -> defer(claim, {:exception, Exception.message(exception)}, opts)
  catch
    kind, reason -> defer(claim, {kind, reason}, opts)
  end

  def dispatch(_claim, _opts), do: {:error, :invalid_inbox_claim}

  defp dispatch_signal(%{item: %{id: item_id, agent_id: agent_id}} = claim, signal, opts) do
    with {:ok, operation} <- operation(agent_id, item_id, signal, opts),
         {:ok, terminal} <- await_terminal(operation, opts),
         {:ok, acknowledged} <- acknowledge(terminal, opts) do
      settle(claim, acknowledged)
    else
      {:error, reason} -> defer(claim, reason, opts)
    end
  end

  defp operation(agent_id, item_id, signal, opts) do
    idempotency_key = idempotency_key(item_id)

    case Agents.find_operation(agent_id, idempotency_key) do
      {:ok, %Operation{state: :pending}} ->
        Agents.submit_operation(agent_id, signal, idempotency_key, operation_options(opts))

      {:ok, %Operation{} = operation} ->
        {:ok, operation}

      {:error, :agent_operation_not_found} ->
        Agents.submit_operation(agent_id, signal, idempotency_key, operation_options(opts))

      {:error, _reason} = error ->
        error
    end
  end

  defp await_terminal(%Operation{state: state} = operation, _opts)
       when state in [:terminal, :acknowledged],
       do: {:ok, operation}

  defp await_terminal(%Operation{} = operation, opts) do
    timeout = Keyword.get(opts, :operation_timeout, @default_operation_timeout)
    deadline = System.monotonic_time(:millisecond) + timeout
    poll_operation(operation.id, deadline, opts)
  end

  defp poll_operation(operation_id, deadline, opts) do
    case Agents.get_operation(operation_id, operation_options(opts)) do
      {:ok, %Operation{state: state} = operation} when state in [:terminal, :acknowledged] ->
        {:ok, operation}

      {:ok, %Operation{}} ->
        if System.monotonic_time(:millisecond) >= deadline do
          {:error, :agent_operation_pending}
        else
          receive do
          after
            Keyword.get(opts, :operation_poll_interval, @default_operation_poll_interval) ->
              poll_operation(operation_id, deadline, opts)
          end
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp acknowledge(%Operation{state: :acknowledged} = operation, _opts),
    do: {:ok, operation}

  defp acknowledge(%Operation{state: :terminal} = operation, opts),
    do: Agents.acknowledge_operation(operation.id, operation_options(opts))

  defp settle(claim, %Operation{result_status: :committed}) do
    case Store.complete(claim.claim_id) do
      {:ok, _item} ->
        {:ok, :delivered}

      {:error, reason} when reason in [:stale_inbox_claim, :inbox_claim_expired] ->
        settled_state(claim.item.id)

      {:error, _reason} = error ->
        error
    end
  end

  defp settle(claim, %Operation{} = operation) do
    dead_letter(claim, "agent_operation_#{operation.result_status}", %{
      "operation_id" => operation.id,
      "result_status" => to_string(operation.result_status)
    })
  end

  defp dead_letter(claim, reason, details) do
    case Store.fail(claim.claim_id, reason, details, permanent: true) do
      {:ok, _item} ->
        {:ok, :dead_letter}

      {:error, stale} when stale in [:stale_inbox_claim, :inbox_claim_expired] ->
        settled_state(claim.item.id)

      {:error, _reason} = error ->
        error
    end
  end

  defp defer(claim, reason, opts) do
    details = %{"reason" => reason_text(reason)}
    delay_ms = Keyword.get(opts, :retry_delay_ms, @default_retry_delay)

    case Store.defer(claim.claim_id, "delivery_deferred", details, delay_ms) do
      {:ok, _item} ->
        {:ok, :deferred}

      {:error, stale} when stale in [:stale_inbox_claim, :inbox_claim_expired] ->
        settled_state(claim.item.id)

      {:error, _reason} = error ->
        error
    end
  end

  defp settled_state(item_id) do
    case Store.get_item(item_id) do
      {:ok, %{state: :completed}} -> {:ok, :delivered}
      {:ok, %{state: :dead_letter}} -> {:ok, :dead_letter}
      {:ok, %{state: state}} when state in [:available, :claimed] -> {:ok, :stale}
      {:ok, %{state: :discarded}} -> {:ok, :stale}
      {:error, :inbox_item_not_found} -> {:ok, :stale}
      {:error, _reason} = error -> error
    end
  end

  defp operation_options(opts),
    do: Keyword.take(opts, [:jido, :timeout, :on_step, :context])

  defp idempotency_key(item_id), do: "inbox-item:" <> item_id

  defp reason_text(reason),
    do: inspect(reason, limit: 20, printable_limit: 500, charlists: :as_lists)
end
