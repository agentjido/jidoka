Mimic.copy(Jidoka.Runtime.TestRuns)

defmodule Jidoka.Runtime.RepairHandoffUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Agent.Address
  alias Jido.{AgentServer, Signal}
  alias Jido.AgentServer.{Pending, TurnResult}
  alias Jidoka.{Agents, Chat, Storage}
  alias Jidoka.Runtime.{RepairHandoff, TestRuns}

  @room %{
    kind: :dm,
    owner: {:human, "owner"},
    direct_agent_id: "operator",
    agents: [%{agent_id: "operator"}]
  }
  @scope %{owner_id: "owner", room_id: "operator-dm", parent_turn: "parent"}
  @parent %{agent_id: "operator", turn_id: "parent"}
  @child %{agent_id: "repair-child", turn_id: "child"}
  @ref %{"session_id" => "old-session", "sequence" => 12, "turn_id" => "source"}
  @args %{
    "failed_run_id" => "failed-run",
    "expected_stream_version" => 3,
    "summary" => "Check the owner's earlier decision.",
    "entries" => [@ref]
  }
  @adapter {Jido.Persistence.ETS, [table: :repair_handoff_unit]}
  @failed_run %{
    id: "failed-run",
    agent_id: "reviewer",
    revision: 3,
    status: :failed,
    stage: :expectation
  }
  @editor %{stream_version: 3, fields: %{"prompt" => "Omit internal changes."}}
  @candidate %{
    "prompt" => "Include internal changes that require a migration. Omit other internal changes.",
    "reason" => "The owner approved an exception for migrations.",
    "regression_check" => "Omit a private rename.",
    "source_turn_ids" => ["source"]
  }

  test "offers each tool only to the bound Turn" do
    assert {:ok, [%{name: "repair_with_history"}]} = RepairHandoff.list_tools(@scope, @parent)
    assert {:ok, []} = RepairHandoff.list_tools(@scope, %{@parent | turn_id: "other"})
    assert {:error, :forbidden} = handoff(@args, %{@parent | turn_id: "other"})

    scope = child_scope([@ref])
    assert {:ok, [%{name: "read_repair_evidence"}]} = RepairHandoff.list_tools(scope, @child)
    assert {:ok, []} = RepairHandoff.list_tools(scope, @parent)
    assert {:error, :forbidden} = read(scope, @parent)
    assert {:error, :forbidden} = read(%{scope | expires_at: System.monotonic_time(:millisecond)})
  end

  test "rejects unusable requests before it reserves a child" do
    reject(&Jido.start_agent/3)
    assert {:error, :invalid_repair_request} = handoff(%{})
    assert {:error, :invalid_repair_request} = handoff(%{@args | "entries" => []})
    assert {:error, :invalid_repair_request} = handoff(%{@args | "entries" => [@ref, @ref]})

    assert {:error, :invalid_repair_request} =
             handoff(%{@args | "entries" => [%{@ref | "sequence" => -1}]})

    expect(Chat, :get_room, fn {:human, "owner"}, "operator-dm" ->
      {:ok, %{@room | kind: :group}}
    end)

    assert {:error, :forbidden} = handoff()

    expect(Chat, :get_room, fn {:human, "owner"}, "operator-dm" -> {:ok, @room} end)

    expect(TestRuns, :get_chat_test, fn "owner", "operator-dm", "failed-run" ->
      {:ok, %{@failed_run | stage: :inference}}
    end)

    assert {:error, :invalid_repair_request} = handoff()
  end

  test "reads only matching entries and rejects the entire read when one entry is missing" do
    expect(Chat, :get_room, 2, fn {:human, "owner"}, "operator-dm" -> {:ok, @room} end)

    expect(Chat, :read_turn_history, 2, fn {:agent, "operator"}, "operator-dm", args ->
      assert args == %{"session_id" => "old-session", "from_sequence" => 12, "limit" => 1}

      {:ok,
       %{entries: [%{session_id: "old-session", sequence: 12, turn_id: "source", text: "Policy"}]}}
    end)

    assert {:ok, %{entries: [%{turn_id: "source", text: "Policy"}]}} = read(child_scope([@ref]))

    expect(Chat, :read_turn_history, fn {:agent, "operator"}, "operator-dm", _args ->
      {:ok,
       %{
         entries: [
           %{session_id: "old-session", sequence: 14, turn_id: "source", text: "Later entry"}
         ]
       }}
    end)

    assert {:error, :evidence_unavailable} =
             read(child_scope([@ref, %{@ref | "sequence" => 13}]))
  end

  test "rejects a stale revision and a second launch for the same parent" do
    valid_request()
    expect(Agents, :editor, fn "reviewer" -> {:ok, %{@editor | stream_version: 4}} end)
    assert {:error, :agent_stream_conflict} = handoff()

    valid_request()
    expect(Agents, :editor, fn "reviewer" -> {:ok, @editor} end)
    reserve({:error, :conflict})
    reject(&Jido.start_agent/3)
    assert {:error, :repair_already_attempted} = handoff()
  end

  test "verifies a cited candidate and returns the base version without saving a revision" do
    worker_request({:ok, completed("```json\n" <> Jason.encode!(@candidate) <> "\n```")})
    expect(Agents, :editor, fn "reviewer" -> {:ok, @editor} end)
    expect(Chat, :get_room, fn {:human, "owner"}, "operator-dm" -> {:ok, @room} end)

    assert handoff() ==
             {:ok,
              Map.merge(@candidate, %{
                "agent_id" => "reviewer",
                "expected_stream_version" => 3,
                "failed_run_id" => "failed-run"
              })}
  end

  test "rejects a candidate when the base changes during the child Turn" do
    worker_request({:ok, completed(Jason.encode!(@candidate))})
    expect(Agents, :editor, fn "reviewer" -> {:ok, %{@editor | stream_version: 4}} end)
    assert {:error, :agent_stream_conflict} = handoff()
  end

  test "rejects citations outside the scope and reports missing evidence" do
    forged = Jason.encode!(%{@candidate | "source_turn_ids" => ["other-source"]})
    worker_request({:ok, completed(forged)})
    assert {:error, :invalid_repair_candidate} = handoff()

    worker_request({:ok, completed(~s({"status":"evidence_unavailable"}))})
    assert {:error, :evidence_unavailable} = handoff()

    worker_request({:ok, completed(Jason.encode!(@candidate), :error)})
    assert {:error, :evidence_unavailable} = handoff()
  end

  test "stops the child when the Turn times out" do
    worker_request({:error, :timeout})
    assert {:error, :repair_unavailable} = handoff()
  end

  defp handoff(args \\ @args, context \\ @parent) do
    RepairHandoff.run_tool(%{name: "repair_with_history", arguments: args}, @scope, context)
  end

  defp read(scope, context \\ @child) do
    RepairHandoff.run_tool(%{name: "read_repair_evidence", arguments: %{}}, scope, context)
  end

  defp child_scope(refs) do
    %{
      child_turn: @child.turn_id,
      child_agent: @child.agent_id,
      expires_at: System.monotonic_time(:millisecond) + 10_000,
      owner_id: @scope.owner_id,
      room_id: @scope.room_id,
      refs: refs
    }
  end

  defp valid_request do
    expect(Chat, :get_room, fn {:human, "owner"}, "operator-dm" -> {:ok, @room} end)

    expect(TestRuns, :get_chat_test, fn "owner", "operator-dm", "failed-run" ->
      {:ok, @failed_run}
    end)
  end

  defp reserve(result) do
    expect(Agents, :operator_version, fn -> {:ok, %{saved: %{model: "openai:gpt-4o-mini"}}} end)
    expect(Storage, :checkpoint_adapter, fn -> @adapter end)

    expect(Storage, :compare_and_swap_checkpoints, fn @adapter, [{key, :not_found, "started"}] ->
      assert String.ends_with?(key, @scope.parent_turn)
      result
    end)
  end

  defp worker_request(result) do
    valid_request()
    expect(Agents, :editor, fn "reviewer" -> {:ok, @editor} end)
    reserve(:ok)

    worker = self()
    pending = %Pending{turn_id: "repair-turn", request_id: "request"}

    expect(Jido, :start_agent, fn Jidoka.Jido, agent, opts ->
      assert String.starts_with?(agent.id, "repair-")
      assert opts[:persistence] == false
      {:ok, worker}
    end)

    expect(AgentServer, :await_ready, fn ^worker -> :ok end)

    expect(AgentServer, :submit, fn ^worker, signal, opts ->
      assert signal.data.model == "openai:gpt-4o-mini"
      assert opts[:turn_id] == signal.id

      assert [{RepairHandoff, %{child_turn: turn, refs: [@ref]}}] =
               opts[:context].jido_ai_tool_sources

      assert turn == signal.id
      pending
    end)

    expect(AgentServer, :await, fn ^pending, 20_000 -> result end)
    expect(AgentServer, :cancel_turn, fn ^worker, _turn -> :ok end)
    expect(Jido, :stop_agent, fn Jidoka.Jido, ^worker -> :ok end)
  end

  defp completed(output, tool_status \\ :ok) do
    %TurnResult{
      turn_id: "repair-turn",
      agent_address: Address.new!(namespace: "jidoka", id: "repair-child"),
      agent_activation_id: "activation",
      status: :committed,
      durability: :memory,
      agent_revision: 1,
      persistence_revision: nil,
      reply:
        Signal.new!(
          "jido.ai.response",
          %{
            status: :completed,
            output: output,
            tool_attempts: [%{tool_name: "read_repair_evidence", status: tool_status}]
          },
          source: "/test"
        )
    }
  end
end
