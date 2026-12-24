defmodule Jidoka.Runtime.OperationsTest do
  use Jidoka.StorageCase, async: false
  use Mimic

  alias Jido.AgentServer
  alias Jidoka.Runtime.SessionStore
  alias JidokaTest.ReviewHost

  setup do
    ReviewHost.start!()
    :ok
  end

  test "a known wait survives restart and a late answer cannot consume the next wait" do
    signal = ReviewHost.request("edit-1")

    assert {:ok, %{status: :waiting, id: id, waits: [wait]} = op} =
             Jidoka.start_operation("review", signal)

    assert {:ok, ^op} = Jidoka.start_operation("review", signal)

    assert {:error, :turn_conflict} =
             Jidoka.start_operation("review", %{signal | data: %{input: "different"}})

    assert {:error, {:turn_outcome_unknown, "edit-1"}} = Jidoka.run("review", signal)
    restart_jido!()
    assert {:ok, ^op} = Jidoka.get_operation(id)
    assert {:ok, []} = Jidoka.list_decisions(:stranger)
    assert {:ok, [first]} = Jidoka.list_decisions(:reviewer)
    assert first.operation_id == id
    assert first.agent_id == "review"
    assert first.definition_version == 1
    assert first.turn_id == "edit-1"
    assert first.wait_id == wait.id
    assert first.prompt == "Approve draft?"
    assert first.choices == ["approve", "revise"]
    assert first.evidence == ["draft:42"]
    refute inspect({op, first}) =~ "private"
    assert {:error, :forbidden} = Jidoka.answer_decision(:observer, first, "approve")
    assert {:error, :invalid_choice} = Jidoka.answer_decision(:reviewer, first, "other")

    assert {:error, :stale_decision} =
             Jidoka.answer_decision(:reviewer, %{first | revision: "wrong"}, "approve")

    assert :ok = Jidoka.answer_decision(:reviewer, first, "approve")
    assert {:ok, [second]} = Jidoka.list_decisions(:reviewer)
    assert second.prompt == "Approve release?"
    refute second.wait_id == first.wait_id
    restart_jido!()
    assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, first, "approve")
    assert {:ok, [^second]} = Jidoka.list_decisions(:reviewer)

    answers =
      ["approve", "revise"]
      |> Task.async_stream(
        fn choice ->
          {choice, Jidoka.answer_decision(:reviewer, second, choice)}
        end,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert [{choice, :ok}] = Enum.filter(answers, fn {_, result} -> result == :ok end)
    assert Enum.count(answers, &match?({_, {:error, :stale_decision}}, &1)) == 1
    assert {:ok, []} = Jidoka.list_decisions(:reviewer)
    assert {:ok, %{status: :completed, result: result} = complete} = Jidoka.get_operation(id)
    assert result["output"] == "1 approve " <> choice
    assert {:ok, ^complete} = Jidoka.start_operation("review", signal)
    assert {:ok, ^result} = Jidoka.run("review", signal)
    assert {:ok, %{sessions: [%{id: ^id}]}} = Jidoka.list_headless_sessions("review", [])
  end

  test "a crash between consecutive waits cannot republish the old decision" do
    assert {:ok, operation} = Jidoka.start_operation("review", ReviewHost.request("two-waits"))
    assert {:ok, [first]} = Jidoka.list_decisions(:reviewer)

    expect(Jido, :call, fn runtime, address, signal, opts ->
      assert {:ok, %{status: :waiting}} =
               Mimic.call_original(Jido, :call, [runtime, address, signal, opts])

      exit(:host_lost)
    end)

    assert {:error, {:turn_outcome_unknown, "two-waits"}} =
             Jidoka.answer_decision(:reviewer, first, "approve")

    restart_jido!()
    assert {:ok, []} = Jidoka.list_decisions(:reviewer)
    assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, first, "approve")

    assert {:ok, %{status: :waiting, waits: [%{path: ["release"]}]}} =
             Jidoka.get_operation(operation.id)

    restart_jido!()
    assert {:ok, [second]} = Jidoka.list_decisions(:reviewer)
    assert second.wait_id != first.wait_id
    assert second.prompt == "Approve release?"
  end

  test "an unacknowledged result blocks a new Turn until the host recovers it" do
    assert {:ok, prior} = Jidoka.start_operation("review", ReviewHost.request("prior"))
    assert {:ok, [first]} = Jidoka.list_decisions(:reviewer)
    assert :ok = Jidoka.answer_decision(:reviewer, first, "approve")
    assert {:ok, [second]} = Jidoka.list_decisions(:reviewer)
    interrupt(:before_save)
    assert catch_exit(Jidoka.answer_decision(:reviewer, second, "revise")) == :host_lost
    restart_jido!()

    next = ReviewHost.request("current")
    assert {:error, :busy} = Jidoka.start_operation("review", next)

    assert {:ok, %{status: :completed, result: %{"turn_id" => "prior"}} = recovered} =
             Jidoka.get_operation(prior.id)

    assert {:ok, current} = Jidoka.start_operation("review", next)
    assert {:ok, [decision]} = Jidoka.list_decisions(:reviewer)
    assert decision.operation_id == current.id
    assert {:ok, ^recovered} = Jidoka.get_operation(prior.id)
    assert {:ok, ^current} = Jidoka.get_operation(current.id)
    assert {:ok, [^decision]} = Jidoka.list_decisions(:reviewer)
  end

  for point <- [:before_save, :before_ack] do
    @tag interruption: point
    test "recover one final result after host loss #{point}", %{interruption: point} do
      signal = ReviewHost.request("recover")
      assert {:ok, op} = Jidoka.start_operation("review", signal)
      assert {:ok, [first]} = Jidoka.list_decisions(:reviewer)
      assert :ok = Jidoka.answer_decision(:reviewer, first, "approve")
      assert {:ok, [second]} = Jidoka.list_decisions(:reviewer)
      interrupt(point)

      assert catch_exit(Jidoka.answer_decision(:reviewer, second, "revise")) == :host_lost
      assert {:ok, address} = Jido.agent_address(Jidoka.Jido, "review")
      assert {:ok, %{status: :committed}} = Jido.turn_result(Jidoka.Jido, address, "recover")
      assert {:ok, %{sessions: sessions}} = Jidoka.list_headless_sessions("review", [])
      assert length(sessions) == if(point == :before_save, do: 0, else: 1)
      restart_jido!()
      reject(&Jido.submit/4)
      reject(&Jido.call/4)
      assert {:ok, []} = Jidoka.list_decisions(:reviewer)

      assert {:error, :rollback_first_read} =
               Repo.transact(fn ->
                 assert {:ok, %{status: :completed, result: %{"output" => "1 approve revise"}}} =
                          Jidoka.get_operation(op.id)

                 {:error, :rollback_first_read}
               end)

      assert {:ok, %{status: :completed, result: result} = recovered} =
               Jidoka.get_operation(op.id)

      assert result["output"] == "1 approve revise"
      assert {:error, :not_found} = Jido.turn_result(Jidoka.Jido, address, "recover")

      assert {:error, :host_rollback} =
               Repo.transact(fn ->
                 assert {:ok, ^recovered} = Jidoka.get_operation(op.id)
                 {:error, :host_rollback}
               end)

      assert {:ok, ^recovered} = Jidoka.get_operation(op.id)
      assert {:ok, ^recovered} = Jidoka.start_operation("review", signal)
      assert {:ok, %{sessions: [_]}} = Jidoka.list_headless_sessions("review", [])
    end
  end

  defp interrupt(:before_save) do
    stub(SessionStore, :append, fn write, turn, session ->
      Mimic.call_original(SessionStore, :append, [write, turn, session])
    end)

    expect(SessionStore, :append, fn _, _, _ -> exit(:host_lost) end)
  end

  defp interrupt(:before_ack) do
    stub(Jido, :acknowledge_turn_result, fn runtime, address, turn ->
      Mimic.call_original(Jido, :acknowledge_turn_result, [runtime, address, turn])
    end)

    expect(Jido, :acknowledge_turn_result, fn _, _, _ -> exit(:host_lost) end)
  end

  test "a dispatch marker without an observed wait or result is uncertain and cannot resubmit" do
    signal = ReviewHost.request("lost")
    pending = %AgentServer.Pending{turn_id: "lost", request_id: "lost"}
    expect(Jido, :submit, fn _, _, _, _ -> pending end)
    expect(AgentServer, :await, fn ^pending, _ -> {:error, :timeout} end)
    expect(AgentServer, :abandon, fn ^pending -> :ok end)
    assert {:ok, %{status: :unknown, waits: []} = op} = Jidoka.start_operation("review", signal)
    restart_jido!()
    reject(&Jido.submit/4)
    assert {:ok, ^op} = Jidoka.get_operation(op.id)
    assert {:ok, ^op} = Jidoka.start_operation("review", signal)
    assert {:ok, []} = Jidoka.list_decisions(:reviewer)

    assert {:error, :turn_conflict} =
             Jidoka.start_operation("review", %{signal | source: "/other"})
  end

  test "the inbox excludes an independent timer and service reply beside a human wait" do
    assert {:ok, %{status: :waiting, waits: waits} = service} =
             Jidoka.start_operation("review", ReviewHost.request("sync", "service.start"))

    assert [timer, reply] = Enum.sort_by(waits, & &1.path)
    assert reply.events == ["service.response"]
    assert is_nil(reply.deadline)
    assert timer.events == []
    assert is_integer(timer.deadline)

    assert {:ok, instance} =
             Jidoka.create_agent_instance("review", "human", definition_version: 1)

    assert {:ok, human} = Jidoka.start_operation(instance.agent_id, ReviewHost.request("draft"))
    restart_jido!()
    assert {:ok, ^service} = Jidoka.get_operation(service.id)
    assert {:ok, [decision]} = Jidoka.list_decisions(:reviewer)
    assert decision.operation_id == human.id
  end
end
