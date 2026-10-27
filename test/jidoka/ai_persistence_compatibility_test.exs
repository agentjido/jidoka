defmodule Jidoka.AIPersistenceCompatibilityTest.Add do
  use Jido.Action,
    id: "jidoka/tests/tools/add",
    vsn: 1,
    name: "add",
    description: "Add two numbers.",
    schema: Zoi.object(%{left: Zoi.number(), right: Zoi.number()}),
    output_schema: Zoi.object(%{value: Zoi.number()})

  @impl Jido.Action
  def run(%{left: left, right: right}, _context), do: {:ok, %{value: left + right}}
end

defmodule Jidoka.AIPersistenceCompatibilityTest.Agent do
  use Jido.AI.Agent,
    id: "jidoka/tests/ai-persistence-agent",
    vsn: 1,
    name: "jidoka_ai_persistence_agent"

  ai do
    reasoning Jido.AI.Reasoning.ReAct

    tools do
      action Jidoka.AIPersistenceCompatibilityTest.Add
    end
  end
end

defmodule Jidoka.AIPersistenceCompatibilityTest do
  use ExUnit.Case, async: false
  import Mimic

  alias Jidoka.AIPersistenceCompatibilityTest.Add
  alias Jidoka.AIPersistenceCompatibilityTest.Agent
  alias Jido.AgentServer, as: Server

  setup :set_mimic_global
  setup :verify_on_exit!

  test "the current AI Agent definition survives authoring and pool persistence" do
    suffix = System.unique_integer([:positive])
    jido = :"jidoka_ai_compatibility_#{suffix}"
    store = {Jido.Persistence.ETS, table: :"jidoka_ai_compatibility_store_#{suffix}"}
    id = "ai-worker"
    registry = registry()

    assert {:ok, json} =
             Jido.Authoring.encode_json(Agent.definition(),
               registry: registry,
               codec: Jido.Agent.Codec
             )

    assert {:ok, definition} =
             Jido.Authoring.decode_json(json,
               registry: registry,
               codec: Jido.Agent.Codec
             )

    assert definition == Agent.definition()
    assert [%{handler: %{kind: :flow, target: Jido.AI.Reasoning.ReAct}}] = definition.routes

    start_supervised!(
      {Jido, name: jido, namespace: "jidoka/ai-compatibility/#{suffix}", persistence: store}
    )

    assert {:ok, ref} = Jido.agent_ref(jido, id)

    assert {:ok, pid} =
             Jido.start_agent_ref(jido, ref, definition,
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    initial = Jido.agent(jido, ref)

    assert :ok = Jido.hibernate_ref(jido, ref)
    assert {:error, :not_found} = Jido.resolve_agent(jido, ref)

    assert {:ok, pid} =
             Jido.start_agent_ref(jido, ref, definition,
               persistence: :inherit,
               persistence_mode: :restore
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    assert Jido.agent(jido, ref) == initial
  end

  test "a restored AI review hydrates only the active fact frontier" do
    suffix = System.unique_integer([:positive])
    jido = :"jidoka_ai_frontier_#{suffix}"
    store = {Jido.Persistence.ETS, table: :"jidoka_ai_frontier_store_#{suffix}"}
    id = "ai-frontier-worker"
    namespace = "jidoka/ai-frontier/#{suffix}"
    {:ok, calls} = Elixir.Agent.start_link(fn -> 0 end)
    test_pid = self()

    expect(ReqLLM, :generate_text, 2, fn model, context, _options ->
      case Elixir.Agent.get_and_update(calls, fn count -> {count + 1, count + 1} end) do
        1 ->
          tool_calls = [ReqLLM.ToolCall.new("add-review", "add", ~s({"left":2,"right":3}))]
          {:ok, tool_response(model, context, tool_calls, "review-tools")}

        2 ->
          send(test_pid, {:second_model_call, self()})

          receive do
            :continue_model_call -> :ok
          end

          {:ok, response(model, context, "Approved result: 5", "review-final")}
      end
    end)

    start_supervised!({Jido, name: jido, namespace: namespace, persistence: store})
    assert {:ok, ref} = Jido.agent_ref(jido, id)

    assert {:ok, server} =
             Jido.start_agent_ref(jido, ref, Agent.definition(),
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Server.await_ready(server)

    request =
      Agent.request_signal!(%{
        input: "Add 2 and 3",
        tool_policy: %{review: ["add"], reason: "addition requires approval"}
      })

    pending = Server.submit(server, request)
    wait = waiting(server)

    assert :ok = Jido.hibernate_ref(jido, ref)
    assert {:error, _reason} = Server.await(pending)

    assert {:ok, restored} =
             Jido.start_agent_ref(jido, ref, Agent.definition(),
               persistence: :inherit,
               persistence_mode: :restore
             )

    assert :ok = Server.await_ready(restored)
    restored_wait = waiting(restored)
    assert restored_wait.id == wait.id

    turn_id = Server.status(restored).active.turn_id
    execution_id = {:jido_execution, Jido.namespace(jido), nil, id, turn_id}

    approval =
      Jido.Signal.new!("jido.ai.review.approved", review_match(restored_wait, "approved"),
        source: "/tests"
      )

    assert :ok = Server.deliver_wait(restored, restored_wait.id, approval)
    assert_receive {:second_model_call, model_call}, 5_000

    assert {:ok, workflow} =
             Runic.Runner.get_workflow(Jido.exec_runner_name(jido), execution_id)

    vertices = Map.values(workflow.graph.vertices)
    assert Enum.any?(vertices, &is_struct(&1, Runic.Workflow.FactRef))
    assert Enum.any?(vertices, &is_struct(&1, Runic.Workflow.Fact))

    send(model_call, :continue_model_call)
    assert :ok = Server.quiesce(restored, timeout: 30_000)

    assert Enum.any?(Server.agent(restored).state.session.thread.entries, fn entry ->
             entry.kind == :ai_message and entry.payload["role"] == "assistant" and
               entry.payload["content"] == "Approved result: 5"
           end)
  end

  defp registry do
    Jido.Authoring.Registry.new!(%{
      {"jidoka/tests/ai-persistence-agent", 1} => {:agent, Agent},
      {"jido.ai/agent", 1} => {:extension, Jido.AI.Agent.Extension},
      {"jido.ai/reasoning/react", 1} => {:flow, Jido.AI.Reasoning.ReAct},
      {"jidoka/tests/tools/add", 1} => {:action, Add},
      {"jidoka/tests/schemas/ai-persistence-agent-state", 1} =>
        {:schema, Agent.definition().schema}
    })
  end

  defp waiting(server, attempts \\ 500)

  defp waiting(server, 0),
    do: flunk("Agent did not enter a review wait: #{inspect(Server.status(server))}")

  defp waiting(server, attempts) do
    case Server.status(server) do
      %{active: %{stage: :waiting}, waits: [wait]} ->
        wait

      _status ->
        Process.sleep(10)
        waiting(server, attempts - 1)
    end
  end

  defp review_match(wait, name) do
    option = Enum.find(wait.options, &(&1.name == name))
    assert option
    option.match
  end

  defp response(model, context, text, id) do
    %ReqLLM.Response{
      id: id,
      model: model,
      context: context,
      finish_reason: :stop,
      message: ReqLLM.Context.assistant(text)
    }
  end

  defp tool_response(model, context, calls, id) do
    %ReqLLM.Response{
      id: id,
      model: model,
      context: context,
      finish_reason: :tool_calls,
      message: ReqLLM.Context.assistant("", tool_calls: calls)
    }
  end
end
