defmodule Jidoka.Agents.OperationsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jido.Signal.Codec, as: SignalCodec
  alias Jidoka.Agents.Operation
  alias JidokaTest.AgentDocuments

  @jido JidokaTest.OperationJido

  setup do
    :ok = Jidoka.Runtime.reconcile([])

    start_supervised!(jido_child_spec(), restart: :temporary)

    opts = [jido: @jido]

    on_exit(fn ->
      if Process.whereis(@jido), do: Jidoka.Runtime.reconcile([], opts)
    end)

    {:ok, opts: opts}
  end

  test "a public operation survives an Instance restart until exact acknowledgement", %{
    opts: opts
  } do
    id = "durable-operation"

    assert {:ok, _agent} =
             Jidoka.create_and_enable_agent(
               AgentDocuments.greeter(id, "Durable operation"),
               opts
             )

    assert {:ok, %{"durability" => "durable", "admission" => admission}} =
             Jidoka.agent_runtime_status(id, opts)

    assert admission in ["open", "quiesced"]

    signal =
      Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/tests/durable-operation")

    assert {:ok, %Operation{state: state} = submitted} =
             Jidoka.submit_agent_operation(id, signal, "request-1", opts)

    assert state in [:submitted, :terminal]
    assert submitted.signal == SignalCodec.to_map(signal)

    refute Map.has_key?(Map.from_struct(submitted), :pid)
    refute Map.has_key?(Map.from_struct(submitted), :pending)

    assert {:ok, %Operation{id: operation_id}} =
             Jidoka.submit_agent_operation(id, signal, "request-1", opts)

    assert operation_id == submitted.id

    assert {:error, {:agent_operation_idempotency_conflict, ^operation_id}} =
             Jidoka.submit_agent_operation(
               id,
               %{signal | data: %{"message" => "Different"}},
               "request-1",
               opts
             )

    terminal = await_terminal(operation_id, opts, 200)
    assert terminal.result_status == :committed
    assert terminal.result["turn_id"] == operation_id
    assert terminal.result["status"] == "committed"

    old_instance = Process.whereis(@jido)
    monitor = Process.monitor(old_instance)
    assert :ok = Supervisor.stop(old_instance)
    assert_receive {:DOWN, ^monitor, :process, ^old_instance, :normal}

    new_instance = restart_instance(200)
    assert new_instance != old_instance
    assert :ok = Jido.Instance.Wake.await_ready(@jido)

    assert {:ok, %Operation{id: ^operation_id, state: :terminal}} =
             Jidoka.get_agent_operation(operation_id, opts)

    assert {:ok, %Operation{state: :acknowledged} = acknowledged} =
             Jidoka.acknowledge_agent_operation(operation_id, opts)

    assert %DateTime{} = acknowledged.acknowledged_at

    assert {:ok, %Operation{state: :acknowledged}} =
             Jidoka.acknowledge_agent_operation(operation_id, opts)

    assert {:ok, %{"admission" => admission}} = Jidoka.agent_runtime_status(id, opts)
    assert admission in ["open", "quiesced"]
  end

  defp await_terminal(_operation_id, _opts, 0), do: flunk("operation did not become terminal")

  defp await_terminal(operation_id, opts, attempts) do
    case Jidoka.get_agent_operation(operation_id, opts) do
      {:ok, %Operation{state: :terminal} = operation} ->
        operation

      {:ok, %Operation{state: :submitted}} ->
        :erlang.yield()
        await_terminal(operation_id, opts, attempts - 1)

      other ->
        flunk("unexpected operation result: #{inspect(other)}")
    end
  end

  defp jido_child_spec do
    {Jido,
     name: @jido,
     namespace: "jidoka/tests/operations",
     persistence: Jidoka.Storage.checkpoint_adapter(),
     agent_server: [persistence: :inherit, idle_policy: :hibernate]}
  end

  defp restart_instance(0), do: flunk("Jido Instance did not restart")

  defp restart_instance(attempts) do
    case start_supervised(jido_child_spec(), restart: :temporary) do
      {:ok, pid} ->
        pid

      {:error, _reason} ->
        receive do
        after
          5 -> :ok
        end

        restart_instance(attempts - 1)
    end
  end
end
