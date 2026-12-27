defmodule Jidoka.Runtime.InstancesTest do
  use Jidoka.StorageCase, async: false

  alias JidokaTest.{DefinitionFixtures, ReviewHost}

  setup do
    ReviewHost.start!()
    %{owner: create_test_owner!()}
  end

  test "two bindings have independent state, pending work and Session history", %{owner: owner} do
    assert {:ok, id} = Jidoka.agent_instance_id("queue:12:34")
    assert {:error, :invalid_instance_key} = Jidoka.agent_instance_id("bad key")
    assert {:error, :instance_not_found} = Jidoka.get_agent_instance(owner, id)
    a = create("queue:12:34", 9)
    assert a.agent_id == id
    b = create("queue:12:batch:34", 19)
    assert a.address.id == "instance:queue:12:34"
    assert b.address.id == "instance:queue:12:batch:34"
    refute a.address == b.address
    assert ^a = create("queue:12:34", 9)

    assert {:error, :instance_conflict} =
             Jidoka.create_agent_instance("review", "queue:12:34",
               definition_version: 1,
               state: %{count: 20}
             )

    assert {:error, :instance_conflict} =
             Jidoka.create_agent_instance("review", "queue:12:34", definition_version: 2)

    assert {:error, :instance_conflict} =
             Jidoka.create_agent_instance("other", "queue:12:34", definition_version: 1)

    assert {:ok, [%{id: "review"}]} = Jidoka.list_agent_definitions()
    restart_jido!(activation: [idle_residency_timeout: 1_000])

    assert {:ok, %{status: :waiting} = first} =
             Jidoka.start_operation(a.agent_id, ReviewHost.request("shared"))

    assert {:ok, pid} = Jido.resolve_agent(Jidoka.Jido, a.address)
    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, {:shutdown, :hibernate}}, 5_000

    assert {:ok, %{status: :waiting} = second} =
             Jidoka.start_operation(b.agent_id, ReviewHost.request("shared"))

    refute first.id == second.id
    assert {:ok, [_, _]} = Jidoka.list_decisions(:reviewer)

    assert {:ok, %{work_state: :waiting, residency: :passivated}} =
             Jidoka.get_agent_instance(owner, a.agent_id)

    assert {:ok, %{work_state: :waiting, residency: :active}} =
             Jidoka.get_agent_instance(owner, b.agent_id)

    restart_jido!()

    assert {:ok, %{instances: [row], next: cursor}} =
             Jidoka.list_agent_instances(owner,
               definition_id: "review",
               definition_version: 1,
               work_state: :waiting,
               limit: 1
             )

    assert row.agent_id == a.agent_id
    assert row.residency == :passivated
    assert row.waits == first.waits
    refute inspect(row) =~ "private"
    refute Map.has_key?(row, :binding_digest)

    assert {:ok, %{instances: [other], next: nil}} =
             Jidoka.list_agent_instances(owner, after: cursor)

    assert other.agent_id == b.agent_id
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, a.address)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, b.address)

    finish(a)
    assert {:ok, %{result: %{"output" => "10 approve approve"}}} = Jidoka.get_operation(first.id)
    assert {:ok, %{status: :waiting}} = Jidoka.get_operation(second.id)

    assert {:ok, %{instances: [completed]}} =
             Jidoka.list_agent_instances(owner, work_state: :completed)

    assert completed.last_outcome == "completed"
    assert completed.session_id == first.id
    assert {:ok, %{sessions: []}} = Jidoka.list_headless_sessions(b.agent_id, [])
    assert {:error, :session_not_found} = Jidoka.Runtime.headless_trace(b.agent_id, first.id)
    assert {:ok, %{sessions: []}} = Jidoka.list_headless_sessions("review", [])
    assert {:ok, %{entries: [_, _]}} = Jidoka.Runtime.headless_trace(a.agent_id, first.id)
    finish(b)
    assert {:ok, %{result: %{"output" => "20 approve approve"}}} = Jidoka.get_operation(second.id)
    restart_jido!()
    assert {:ok, next} = Jidoka.start_operation(a.agent_id, ReviewHost.request("again"))
    finish(a)
    assert {:ok, %{result: %{"output" => "11 approve approve"}}} = Jidoka.get_operation(next.id)
    assert {:ok, %{sessions: [_, _]}} = Jidoka.list_headless_sessions(a.agent_id, [])
  end

  test "a waiting decision keeps its revision after the author publishes a change", %{
    owner: owner
  } do
    assert {:ok, %{document: template}} = Jidoka.get_agent_definition("review")
    original = %{template | "id" => "drafts", "name" => "First"}
    assert {:ok, _} = Jidoka.create_agent(original)

    assert {:ok, pending} =
             Jidoka.create_agent_instance("drafts", "pending", definition_version: 1)

    assert {:ok, op} = Jidoka.start_operation(pending.agent_id, ReviewHost.request("draft"))
    assert {:ok, [first]} = Jidoka.list_decisions(:reviewer)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent("drafts", %{original | "name" => "Second"},
               expected_stream_version: 1
             )

    restart_jido!()
    assert {:ok, [^first]} = Jidoka.list_decisions(:reviewer)
    assert first.definition_version == 1
    finish(pending)
    assert {:ok, %{status: :completed, definition_version: 1}} = Jidoka.get_operation(op.id)
    assert {:ok, %{definition_version: 1}} = Jidoka.get_agent_instance(owner, pending.agent_id)
  end

  test "removed code leaves the checkpoint intact until the implementation returns" do
    instance = create("review", 7)
    assert {:ok, op} = Jidoka.start_operation(instance.agent_id, ReviewHost.request("old"))
    restart_jido!()
    assert {:ok, [decision]} = Jidoka.list_decisions(:reviewer)
    assert :ok = stop_supervised(Jidoka.Agents.Declarations)
    assert {:ok, before} = Jidoka.Storage.checkpoint_records()

    assert {:error, {:incompatible_definition, "review", 1}} =
             Jidoka.activate_agent(instance.agent_id, definition_version: 1)

    assert {:error, {:incompatible_definition, "review", 1}} =
             Jidoka.answer_decision(:reviewer, decision, "approve")

    assert {:ok, ^before} = Jidoka.Storage.checkpoint_records()
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, instance.address)
    start_supervised!({Jidoka.Agents.Declarations, {ReviewHost, :fixture}})
    finish(instance)
    assert {:ok, %{result: %{"output" => "8 approve approve"}}} = Jidoka.get_operation(op.id)
  end

  test "a new revision does not replace a pinned template or its declared Agent history", %{
    owner: owner
  } do
    definition =
      DefinitionFixtures.document("session", "First", %{
        "id" => "fixture/action-session",
        "vsn" => 1
      })

    assert {:ok, _} = Jidoka.create_agent(definition)
    assert {:ok, old} = Jidoka.create_agent_instance("session", "old", definition_version: 1)
    signal = ReviewHost.request("same", "fixture.session.request")
    assert {:ok, declared} = Jidoka.run("session", signal)

    assert {:ok, _} =
             Jidoka.revise_agent("session", %{definition | "name" => "Second"},
               expected_stream_version: 1
             )

    assert {:ok, new} = Jidoka.create_agent_instance("session", "new", definition_version: 2)
    assert {:ok, old_result} = Jidoka.run(old.agent_id, signal)
    assert {:ok, new_result} = Jidoka.run(new.agent_id, signal)
    assert 3 == MapSet.size(MapSet.new([old_result, new_result, declared]))

    for {instance, version} <- [{old, 1}, {new, 2}] do
      assert {:ok, %{instances: [row]}} =
               Jidoka.list_agent_instances(owner,
                 definition_id: "session",
                 definition_version: version
               )

      assert row.agent_id == instance.agent_id
      assert row.definition_version == version
      assert {:ok, %{agent: agent}} = snapshot(instance)
      assert agent.metadata["jidoka_runtime_definition_version"] == version
    end

    assert {:ok, ^declared} = Jidoka.run("session", signal)
    assert {:ok, %{sessions: [_]}} = Jidoka.list_headless_sessions("session", [])

    assert {:error, :instance_revision_conflict} =
             Jidoka.activate_agent(old.agent_id, definition_version: 2)
  end

  test "only the owner can query the fleet through the application API", %{owner: owner} do
    instance = create("watch", 0)

    assert {:ok, %{status: :waiting}} =
             Jidoka.start_operation(
               instance.agent_id,
               ReviewHost.request("service", "service.start")
             )

    for caller <- [nil, :agent, %{owner | id: Ecto.UUID.generate()}] do
      assert {:error, :forbidden} = Jidoka.get_agent_instance(caller, instance.agent_id)
      assert {:error, :forbidden} = Jidoka.list_agent_instances(caller)
    end

    assert {:ok, %{next_wake: wake}} = Jidoka.get_agent_instance(owner, instance.agent_id)
    assert is_integer(wake)
    assert {:error, :instance_not_found} = Jidoka.get_agent_instance(owner, "review")
    assert {:ok, %{instances: []}} = Jidoka.list_agent_instances(owner, definition_version: 2)
    assert {:error, :invalid_instance_page} = Jidoka.list_agent_instances(owner, limit: 0)
  end

  test "a per-Address timeout records a failed Turn and keeps the other instance waiting", %{
    owner: owner
  } do
    fast = create("fast", 1)
    slow = create("slow", 1)
    restart_jido!(activation: [turn_timeouts: %{fast.address => 0, slow.address => :infinity}])

    assert {:ok, %{status: :failed, result: %{"status" => "timed_out"}} = failed} =
             Jidoka.start_operation(fast.agent_id, ReviewHost.request("expires"))

    assert {:ok, %{status: :waiting}} =
             Jidoka.start_operation(slow.agent_id, ReviewHost.request("retained"))

    restart_jido!()
    assert {:ok, %{instances: [row]}} = Jidoka.list_agent_instances(owner, work_state: :failed)
    assert row.agent_id == fast.agent_id
    assert row.last_outcome == "timed_out"
    assert row.session_id == failed.id
    assert row.waits == []
    assert {:ok, ^failed} = Jidoka.get_operation(failed.id)

    assert {:ok, %{sessions: [%{status: "timed_out"}]}} =
             Jidoka.list_headless_sessions(fast.agent_id, [])

    assert {:ok, [decision]} = Jidoka.list_decisions(:reviewer)
    assert decision.agent_id == slow.agent_id
  end

  test "a colon in a new key cannot adopt or overwrite an existing Address", %{owner: owner} do
    key = "case:queue:12"
    assert {:ok, original} = Jido.agent_address(Jidoka.Jido, key)
    definition = Jido.Agent.definition(JidokaTest.Agents.ReviewAgent)

    assert {:ok, ^original} =
             Jido.create_agent(Jidoka.Jido, original, definition, state: %{count: 77})

    created = create(key, 2)
    assert created.agent_id == "instance:" <> key
    restart_jido!()
    assert ^created = create(key, 2)
    assert {:ok, %{instances: [row]}} = Jidoka.list_agent_instances(owner)
    assert row.agent_id == created.agent_id
    assert {:error, :instance_not_found} = Jidoka.get_agent_instance(owner, key)
    assert {:ok, pid} = Jido.activate_agent(Jidoka.Jido, original)
    assert :ok = Jido.AgentServer.await_ready(pid)
    assert %{agent: %{state: %{count: 77}}} = Jido.AgentServer.snapshot(pid)
    assert {:error, :not_found} = Jido.resolve_agent(Jidoka.Jido, created.address)
  end

  defp create(key, count) do
    assert {:ok, instance} =
             Jidoka.create_agent_instance("review", key,
               definition_version: 1,
               state: %{count: count}
             )

    instance
  end

  defp finish(instance) do
    for _ <- 1..2 do
      assert {:ok, decisions} = Jidoka.list_decisions(:reviewer)
      decision = Enum.find(decisions, &(&1.agent_id == instance.agent_id))
      assert :ok = Jidoka.answer_decision(:reviewer, decision, "approve")
    end
  end

  defp snapshot(instance) do
    with {:ok, pid} <- Jido.resolve_agent(Jidoka.Jido, instance.address),
         do: {:ok, Jido.AgentServer.snapshot(pid)}
  end
end
