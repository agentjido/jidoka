defmodule Jidoka.Runtime.OperationsUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Runtime.{Decisions, Operations, SessionStore, WorkStore}
  alias JidokaTest.{OperationFixture, ReviewHost}
  import OperationFixture, except: [setup: 1]

  @moduletag :unit
  @behaviour Jidoka.Runtime.DecisionPolicy

  setup {OperationFixture, :setup}

  @impl true
  def describe(wait) do
    {:ok, description} = ReviewHost.describe(wait)
    Process.get(:description, fn value -> {:ok, value} end).(description)
  end

  @impl true
  def authorize?(caller, action, decision) do
    if caller == :broken, do: raise("policy failed")
    ReviewHost.authorize?(caller, action, decision)
  end

  test "a decision is reconstructed from the host policy and delivered only to the exact wait" do
    submit(:waiting)
    signal = ReviewHost.request("turn")

    assert {:ok, %{status: :waiting, waits: [wait]} = op} =
             Jidoka.start_operation("review", signal)

    assert wait.id == "a"
    refute inspect({row(), op}) =~ "private"
    assert {:ok, ^op} = Jidoka.get_operation(op.id)
    assert {:ok, ^op} = Jidoka.start_operation("review", signal)

    assert {:error, :turn_conflict} =
             Jidoka.start_operation("review", %{signal | source: "/other"})

    assert {:ok, []} = Jidoka.list_decisions(:denied)
    assert {:ok, [decision]} = Jidoka.list_decisions(:observer)
    refute inspect(decision) =~ "private"
    assert decision.operation_id == op.id
    assert {:error, :forbidden} = Jidoka.answer_decision(:observer, decision, "approve")
    assert {:error, :invalid_choice} = Jidoka.answer_decision(:reviewer, decision, "send")

    assert {:error, :stale_decision} =
             Jidoka.answer_decision(:reviewer, %{decision | choices: []}, "approve")

    assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, %{}, "approve")

    expect(Jido, :call, fn Jidoka.Jido, %{id: "review"}, answer, opts ->
      assert opts[:resume_wait] == {"turn", "a"}
      assert answer.type == "review.answer"
      assert answer.data == %{ticket: "private-match", choice: "revise"}
      {:ok, %{turn(:waiting) | waits: [wait("b")]}}
    end)

    assert :ok = Jidoka.answer_decision(:reviewer, decision, "revise")
    assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, decision, "revise")
    assert {:ok, [%{wait_id: "b"} = next]} = Jidoka.list_decisions(:reviewer)
    refute next.revision == decision.revision

    expect(Jido, :call, fn _, _, _, opts ->
      assert opts[:resume_wait] == {"turn", "b"}
      {:ok, turn(:committed)}
    end)

    assert :ok = Jidoka.answer_decision(:reviewer, next, "approve")
    assert {:ok, %{status: :completed, result: result} = done} = Jidoka.get_operation(op.id)
    assert result["output"] == "private reply"
    assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, next, "revise")
    assert {:ok, ^done} = Jidoka.start_operation("review", signal)
    assert {:ok, ^result} = Jidoka.run("review", signal)
    assert row().work_state == "completed"
    refute inspect(row()) =~ "private"
    assert {:ok, session} = Jidoka.Runtime.get_session(op.id)
    assert session.metadata["jidoka_request"]["operation"] == %{"definition_id" => "review"}
  end

  test "a new policy revision or a closed wait denies delivery" do
    submit(:waiting)
    assert {:ok, _} = Jidoka.start_operation("review", ReviewHost.request("turn"))
    assert {:ok, [first]} = Jidoka.list_decisions(:reviewer)
    Application.put_env(:jidoka, :decision_policy, __MODULE__)

    Process.put(:description, fn description ->
      {:ok, put_in(description, [:choices, "approve"], {"review.answer", %{choice: "changed"}})}
    end)

    assert {:ok, [changed]} = Jidoka.list_decisions(:reviewer)
    refute first.revision == changed.revision
    assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, first, "approve")

    for error <- [:stale_wait, :stale_turn] do
      expect(Jido, :call, fn _, _, _, _ -> {:error, error} end)
      assert {:error, :stale_decision} = Jidoka.answer_decision(:reviewer, changed, "approve")
    end

    expect(Jido, :call, fn _, _, _, _ -> exit(:disconnected) end)

    assert {:error, {:turn_outcome_unknown, "turn"}} =
             Jidoka.answer_decision(:reviewer, changed, "approve")

    assert {:ok, []} = Jidoka.list_decisions(:broken)
    assert {:error, :forbidden} = Jidoka.list_decisions(nil)
    Application.delete_env(:jidoka, :decision_policy)
    assert {:error, :forbidden} = Jidoka.list_decisions(:reviewer)
    assert {:error, :forbidden} = Jidoka.answer_decision(:reviewer, first, "approve")
  end

  test "timer-only waits and invalid policy data never become decisions" do
    submit(:waiting)
    assert {:ok, op} = Jidoka.start_operation("review", ReviewHost.request("turn"))
    Application.put_env(:jidoka, :decision_policy, __MODULE__)

    for describe <- [
          fn _ -> raise "policy failed" end,
          fn _ -> :ignore end,
          fn d -> {:ok, %{d | evidence: ["https://invalid.example/private"]}} end,
          fn d -> {:ok, %{d | evidence: ["ref?secret"]}} end,
          fn d -> {:ok, %{d | prompt: ""}} end,
          fn d -> {:ok, put_in(d, [:choices, "approve"], {"unrelated", %{}})} end,
          fn d -> {:ok, put_in(d, [:choices, "approve"], :invalid)} end
        ] do
      Process.put(:description, describe)
      assert {:ok, []} = Jidoka.list_decisions(:reviewer)
    end

    Process.put(:description, fn _ -> send(self(), :timer_described) end)
    timer = %{wait() | options: [%{event: nil, deadline: 77}]}
    stub(Jido, :status, fn _, _ -> status(:waiting, :active, [timer]) end)
    assert {:ok, []} = Jidoka.list_decisions(:reviewer)
    refute_received :timer_described
    assert {:ok, %{waits: [%{events: [], deadline: 77}]}} = Jidoka.get_operation(op.id)
  end

  test "a dispatch failure is unknown until the retained result is available" do
    signal = ReviewHost.request("turn")
    expect(Jido, :submit, fn _, _, _, _ -> {:error, :transport_closed} end)
    stub(Jido, :status, fn _, _ -> status(:idle, :active) end)
    assert {:ok, %{status: :unknown} = pending} = Jidoka.start_operation("review", signal)
    reject(&Jido.submit/4)
    assert {:ok, ^pending} = Jidoka.start_operation("review", signal)
    assert {:ok, ^pending} = Jidoka.get_operation(pending.id)
    stub(Jido, :turn_result, fn _, _, {:chain, "turn"} -> {:ok, turn(:uncertain)} end)
    assert {:ok, ^pending} = Jidoka.get_operation(pending.id)
    stub(Jido, :turn_result, fn _, _, {:chain, "turn"} -> {:ok, turn(:timed_out)} end)
    assert %{work_state: :failed, last_outcome: "timed_out"} = Operations.observe(row())
    assert {:ok, ^pending} = Operations.read(pending.id)

    expect(Jido, :acknowledge_turn_result, fn _, _, "turn" ->
      assert row().work_state == "failed"
      :ok
    end)

    assert {:ok, %{status: :failed, result: %{"status" => "timed_out"}}} =
             Jidoka.get_operation(pending.id)

    assert {:error, :stale_decision} = Decisions.resolve(:reviewer, pending, %{}, "approve")
  end

  test "a newer checkpoint hides stale wait IDs until explicit operation recovery" do
    submit(:waiting)
    assert {:ok, op} = Jidoka.start_operation("review", ReviewHost.request("turn"))
    passivated = %{status(:waiting, :passivated) | persistence_revision: 2}
    stub(Jido, :status, fn _, _ -> passivated end)
    assert {:ok, []} = Jidoka.list_decisions(:reviewer)
    assert {:ok, %{status: :waiting, waits: []}} = Operations.read(op.id)
    expect(Jido, :activate_agent, fn _, _ -> {:ok, self()} end)

    expect(Jido.AgentServer, :status, fn _ -> status(:running, :active) end)

    expect(Jido.AgentServer, :status, fn _ ->
      %{status(:waiting, :active, [wait("second")]) | persistence_revision: 2}
    end)

    assert {:ok, %{waits: [%{id: "second"}]}} = Jidoka.get_operation(op.id)
    assert {:ok, [%{wait_id: "second"}]} = Jidoka.list_decisions(:reviewer)
  end

  test "a matching retry repairs a live wait before the next restart" do
    submit(:waiting)
    signal = ReviewHost.request("turn")
    assert {:ok, op} = Jidoka.start_operation("review", signal)
    reject(&Jido.submit/4)
    reject(&Jido.activate_agent/2)
    stub(Jido, :status, fn _, _ -> status(:running, :active) end)
    assert {:ok, %{status: :running, waits: []}} = Jidoka.get_operation(op.id)

    stub(Jido, :status, fn _, _ ->
      %{status(:waiting, :active, [wait("second")]) | persistence_revision: 2}
    end)

    assert {:ok, %{id: id, waits: [%{id: "second"}]}} = Jidoka.start_operation("review", signal)
    assert id == op.id
    stub(Jido, :status, fn _, _ -> %{status(:waiting, :passivated) | persistence_revision: 2} end)
    assert {:ok, [%{wait_id: "second", operation_id: ^id}]} = Jidoka.list_decisions(:reviewer)
  end

  test "an unclaimed reservation can only be dispatched by the original request" do
    signal = ReviewHost.request("turn")
    id = SessionStore.headless_id("review", signal.id)
    expect(SessionStore, :begin_submission, fn _, _ -> {:error, :busy} end)
    assert {:error, :busy} = Jidoka.start_operation("review", signal)
    assert {:ok, %{status: :reserved, id: ^id}} = Jidoka.get_operation(id)
    assert {:ok, []} = Jidoka.list_decisions(:reviewer)

    assert {:error, :turn_conflict} =
             Jidoka.start_operation("review", %{signal | source: "/other"})

    stub(SessionStore, :begin_submission, fn write, turn ->
      Mimic.call_original(SessionStore, :begin_submission, [write, turn])
    end)

    submit(:committed)
    assert {:ok, %{status: :completed, id: ^id} = done} = Jidoka.start_operation("review", signal)
    expect(Jido, :agent_address, fn _, _ -> {:error, :offline} end)
    assert {:ok, ^done} = Jidoka.get_operation(id)
  end

  test "operation IDs cannot open untracked Sessions or missing submissions" do
    assert {:error, :invalid_agent_id} = Jidoka.start_operation("", "text")
    assert {:error, :invalid_run_request} = Jidoka.start_operation("review", "")
    assert {:error, :operation_not_found} = Jidoka.get_operation("other")
    id = SessionStore.headless_id("review", "turn")
    assert {:error, :operation_not_found} = Jidoka.get_operation(id)
    submit(:committed)
    assert {:ok, _} = Jidoka.run("review", ReviewHost.request("turn"))
    assert {:error, :operation_not_found} = Jidoka.get_operation(id)
    assert {:error, :instance_not_found} = WorkStore.get("review")
  end
end
