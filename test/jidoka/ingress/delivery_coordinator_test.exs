defmodule Jidoka.Ingress.DeliveryCoordinatorTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Agents.Operation
  alias Jidoka.Ingress
  alias Jidoka.Ingress.{DeliveryCoordinator, Store}
  alias Jidoka.Runtime
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "automatically delivers one Inbox item through a durable Agent operation" do
    id = unique_id("automatic")
    assert {:ok, _agent} = Agents.create_and_enable(AgentDocuments.greeter(id, "Automatic"))

    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/tests/inbox")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)

    coordinator = start_coordinator("automatic")

    assert {:ok,
            %{
              candidates: 1,
              claimed: 1,
              delivered: 1,
              failed: 0
            }} = DeliveryCoordinator.run_once(coordinator, delivery_options())

    assert {:ok, %{state: :completed}} = Ingress.get_item(item.id)

    assert {:ok,
            %Operation{
              state: :acknowledged,
              result_status: :committed
            }} = Agents.find_operation(id, idempotency_key(item.id))

    assert {:ok, %{runtime: %{state: %{"greetings" => 1}}}} = Agents.get(id)
  end

  test "a restarted coordinator resumes one active durable claim" do
    id = unique_id("restart")
    assert {:ok, _agent} = Agents.create_and_enable(AgentDocuments.greeter(id, "Restart"))

    signal = Signal.new!("agent.greet", %{"message" => "Once"}, source: "/tests/restart")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)

    first_id = {:delivery_coordinator, make_ref()}
    first_name = {:global, first_id}
    start_coordinator_child(first_id, first_name)
    assert {:ok, %{claim_id: claim_id}} = Store.claim_next(id, lease_ms: 10_000)
    stop_supervised!(first_id)

    second_name = start_coordinator("restart-second")

    assert {:ok, %{delivered: 1, failed: 0}} =
             DeliveryCoordinator.run_once(second_name, delivery_options())

    assert {:ok, %{state: :completed, claim_id: nil}} = Ingress.get_item(item.id)
    assert {:ok, [accepted, claim, complete]} = Ingress.lifecycle(item.id)
    assert accepted.transition == "accepted"
    assert claim.metadata["claim_id"] == claim_id
    assert complete.transition == "complete"
    assert {:ok, %{runtime: %{state: %{"greetings" => 1}}}} = Agents.get(id)
  end

  test "acknowledged operation recovery settles the claim without a second mutation" do
    id = unique_id("ack-gap")
    assert {:ok, _agent} = Agents.create_and_enable(AgentDocuments.greeter(id, "Ack gap"))

    signal = Signal.new!("agent.greet", %{"message" => "One"}, source: "/tests/ack-gap")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:ok, %{claim_id: _claim_id}} = Store.claim_next(id, lease_ms: 10_000)

    assert {:ok, operation} =
             Agents.submit_operation(id, signal, idempotency_key(item.id))

    assert {:ok, %Operation{state: :terminal} = terminal} = await_terminal(operation.id)
    assert {:ok, %Operation{state: :acknowledged}} = Agents.acknowledge_operation(terminal.id)

    coordinator = start_coordinator("ack-gap")

    assert {:ok, %{delivered: 1, failed: 0}} =
             DeliveryCoordinator.run_once(coordinator, delivery_options())

    assert {:ok, %{state: :completed}} = Ingress.get_item(item.id)
    assert {:ok, %{runtime: %{state: %{"greetings" => 1}}}} = Agents.get(id)
  end

  test "a disabled Agent leaves accepted work waiting until it is enabled" do
    id = unique_id("disabled")
    assert {:ok, _agent} = Agents.create(AgentDocuments.greeter(id, "Disabled"))

    signal = Signal.new!("agent.greet", %{"message" => "Wait"}, source: "/tests/disabled")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)

    coordinator = start_coordinator("disabled")

    assert {:ok, %{waiting: 1, delivered: 0}} =
             DeliveryCoordinator.run_once(coordinator, delivery_options(retry_delay_ms: 1))

    assert {:ok, %{state: :available, attempt_count: 0, failure_code: nil}} =
             Ingress.get_item(item.id)

    assert {:ok, _agent} = Agents.enable(id)
    wait_for_retry()

    assert {:ok, %{delivered: 1}} =
             DeliveryCoordinator.run_once(coordinator, delivery_options(retry_delay_ms: 1))

    assert {:ok, %{state: :completed}} = Ingress.get_item(item.id)
  end

  defp start_coordinator(label) do
    id = {:delivery_coordinator, label, make_ref()}
    name = {:global, id}
    start_coordinator_child(id, name)
    name
  end

  defp start_coordinator_child(id, name) do
    start_supervised!(
      Supervisor.child_spec(
        {DeliveryCoordinator,
         name: name,
         enabled: false,
         lease_ms: 10_000,
         operation_timeout: 5_000,
         operation_poll_interval: 5,
         retry_delay_ms: 5},
        id: id,
        restart: :temporary
      )
    )
  end

  defp delivery_options(overrides \\ []) do
    Keyword.merge(
      [operation_timeout: 5_000, operation_poll_interval: 5, retry_delay_ms: 5],
      overrides
    )
  end

  defp await_terminal(operation_id, attempts \\ 500)

  defp await_terminal(_operation_id, 0), do: {:error, :operation_timeout}

  defp await_terminal(operation_id, attempts) do
    case Agents.get_operation(operation_id) do
      {:ok, %Operation{state: :terminal} = operation} ->
        {:ok, operation}

      {:ok, %Operation{}} ->
        receive do
        after
          5 -> await_terminal(operation_id, attempts - 1)
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp wait_for_retry do
    receive do
    after
      5 -> :ok
    end
  end

  defp idempotency_key(item_id), do: "inbox-item:" <> item_id
  defp unique_id(label), do: "#{label}-#{System.unique_integer([:positive])}"
end
