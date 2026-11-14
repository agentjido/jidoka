defmodule Jidoka.Agents.DeletionTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence
  alias Jidoka.{Agents, Ingress, Runtime}
  alias Jidoka.Agents.Deletion
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "permanent deletion removes product records and retains both tombstones" do
    id = "deleted-agent"
    document = AgentDocuments.greeter(id, "Deleted Agent")

    assert {:ok, %{stored: %{enabled: true}}} =
             Jidoka.create_and_enable_agent(document, activation: :eager)

    signal =
      Jido.Signal.new!("agent.greet", %{"message" => "Reject me"}, source: "/tests/deletion")

    assert {:ok, {:created, _item}} = Ingress.put(id, signal)
    assert {:ok, address} = Jido.agent_address(Jidoka.Jido, id)

    assert {:ok,
            %Deletion{
              agent_id: ^id,
              state: :completed,
              runtime_deleted_at: %DateTime{},
              deleted_at: %DateTime{}
            } = tombstone} = Jidoka.delete_agent(id)

    assert {:ok, ^tombstone} = Jidoka.delete_agent(id)
    assert {:ok, ^tombstone} = Jidoka.get_agent_deletion(id)
    assert {:error, :deleted} = Persistence.load_agent_address(Jidoka.Jido, address)
    assert {:error, :agent_deleted} = Agents.get(id)
    assert {:error, :agent_deleted} = Ingress.get(id)
    assert {:error, :agent_deleted} = Jidoka.create_agent(document)
  end

  test "a claimed Inbox item keeps deletion pending and blocks new work" do
    id = "delete-claimed"
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(id, "Claimed"))

    signal =
      Jido.Signal.new!("agent.greet", %{"message" => "In flight"}, source: "/tests/deletion")

    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:ok, %{item: %{id: item_id}, claim_id: claim_id}} = Ingress.claim(id)
    assert is_binary(claim_id)
    assert item_id == item.id

    assert {:error,
            {:agent_deletion_pending, ^id,
             %{inbox_item_id: ^item_id, operation_ids: [], run_ids: []}}} =
             Jidoka.delete_agent(id)

    assert {:ok, %Deletion{state: :inactive}} = Jidoka.get_agent_deletion(id)
    assert {:error, :agent_deleting} = Ingress.put(id, signal)
    assert {:error, :agent_deleting} = Jidoka.call(id, "agent.greet", %{"message" => "No"})
  end

  test "a nonterminal durable run keeps deletion pending" do
    id = "delete-active-run"
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(id, "Active run"))

    assert {:ok, run} =
             Jidoka.start_background_run(
               id,
               :agent_approval,
               %{"prompt" => "Approve deletion?", "details" => %{}},
               "delete-approval",
               now: 1_000
             )

    assert run.state == :waiting

    assert {:error,
            {:agent_deletion_pending, ^id,
             %{inbox_item_id: nil, operation_ids: [], run_ids: [run_id]}}} =
             Jidoka.delete_agent(id)

    assert run_id == run.id
    assert {:ok, %Deletion{state: :inactive}} = Jidoka.get_agent_deletion(id)
  end

  test "retry resumes after Jido deletion and before product cleanup" do
    id = "delete-retry"
    assert {:ok, _agent} = Jidoka.create_agent(AgentDocuments.greeter(id, "Retry"))

    failed_opts = [
      on_step: fn
        :after_runtime_delete, ^id -> {:error, :injected_after_runtime_delete}
        _step, _agent_id -> :ok
      end
    ]

    assert {:error, :injected_after_runtime_delete} = Jidoka.delete_agent(id, failed_opts)
    assert {:ok, %Deletion{state: :runtime_deleted}} = Jidoka.get_agent_deletion(id)

    assert {:ok, %Deletion{state: :completed}} = Jidoka.delete_agent(id)
  end
end
