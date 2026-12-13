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
    name: "jidoka_ai_persistence_agent",
    id: "jidoka/tests/ai-persistence-agent",
    vsn: 1

  ai do
    reasoning Jido.AI.Reasoning.ReAct do
      model "openai:gpt-5-mini"
    end

    tools do
      action Jidoka.AIPersistenceCompatibilityTest.Add
    end
  end
end

defmodule Jidoka.AIPersistenceCompatibilityTest do
  use Jidoka.StorageCase, async: false
  import Mimic

  alias Jidoka.AIPersistenceCompatibilityTest.Add
  alias Jidoka.AIPersistenceCompatibilityTest.Agent
  alias Jido.AgentServer, as: Server

  setup :set_mimic_global
  setup :verify_on_exit!

  setup do
    start_supervised!(Jido.Persistence.ETS)
    :ok
  end

  test "the current AI Agent definition survives authoring and pool persistence" do
    suffix = System.unique_integer([:positive])
    jido = :"jidoka_ai_compatibility_#{suffix}"
    store = {Jido.Persistence.ETS, table: :"jidoka_ai_compatibility_store_#{suffix}"}
    id = "ai-worker"
    registry = registry()

    assert {:ok, json} =
             Jido.Codec.encode_json(Agent.definition(),
               catalog: registry,
               codec: Jido.Agent.Codec
             )

    assert {:ok, definition} =
             Jido.Codec.decode_json(json,
               catalog: registry,
               codec: Jido.Agent.Codec
             )

    assert definition == Agent.definition()
    assert [%{handler: %{kind: :flow, target: Jido.AI.Reasoning.ReAct}}] = definition.routes

    start_supervised!(
      {Jido, name: jido, namespace: "jidoka/ai-compatibility/#{suffix}", persistence: store}
    )

    assert {:ok, ref} = Jido.agent_address(jido, id)

    assert {:ok, pid} =
             Jido.start_agent(jido, definition,
               id: ref.id,
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    initial = Server.snapshot(pid).agent

    assert {:ok, %Jido.AgentServer.Snapshot{}} = Server.stop(pid)
    assert {:error, :not_found} = Jido.resolve_agent(jido, ref)

    assert {:ok, pid} =
             Jido.start_agent(jido, definition,
               id: ref.id,
               persistence: :inherit,
               persistence_mode: :restore
             )

    assert :ok = Jido.AgentServer.await_ready(pid)
    assert Server.snapshot(pid).agent == initial
  end

  test "a durable AI review survives activation loss and approval" do
    suffix = System.unique_integer([:positive])
    jido = :"jidoka_ai_frontier_#{suffix}"
    store = {Jido.Persistence.ETS, table: :"jidoka_ai_frontier_store_#{suffix}"}
    id = "ai-frontier-worker"
    namespace = "jidoka/ai-frontier/#{suffix}"
    calls = start_supervised!({Elixir.Agent, fn -> 0 end})
    test_pid = self()
    JidokaTest.InferenceStream.install_connections!()

    expect(ReqLLM, :generate_text, 2, fn model, context, options ->
      case Elixir.Agent.get_and_update(calls, fn count -> {count + 1, count + 1} end) do
        1 ->
          assert options[:api_key] == "fixture-work"
          tool_calls = [ReqLLM.ToolCall.new("add-review", "add", ~s({"left":2,"right":3}))]
          {:ok, tool_response(model, context, tool_calls, "review-tools")}

        2 ->
          assert options[:api_key] == "fixture-rotated"
          send(test_pid, {:second_model_call, self()})

          receive do
            :continue_model_call -> :ok
          end

          {:ok, response(model, context, "Approved result: 5", "review-final")}
      end
    end)

    start_supervised!({Jido, name: jido, namespace: namespace, persistence: store})
    assert {:ok, ref} = Jido.agent_address(jido, id)

    assert {:ok, server} =
             Jido.start_agent(jido, Agent.definition(),
               id: ref.id,
               persistence: :inherit,
               persistence_mode: :create
             )

    assert :ok = Server.await_ready(server)

    request =
      Agent.request_signal!(%{
        input: "Add 2 and 3",
        tool_policy: %{review: ["add"], reason: "addition requires approval"}
      })

    pending =
      Server.submit(server, request,
        turn_id: request.id,
        result_handoff: true,
        context: %{
          jido_ai_inference_client: Jidoka.Inference.Client,
          jido_ai_inference_binding: {"work", 1}
        }
      )

    assert {:ok, %Jido.AgentServer.TurnResult{status: :waiting, waits: [wait]}} =
             Server.await(pending, 30_000)

    assert {:error, :quiesce_timeout} = Server.stop(server, :shutdown, 100)

    assert JidokaTest.InferenceStream.waiting(server).id == wait.id

    %{pid: activation} =
      Enum.find(
        Supervisor.which_children(Jido.Instance.Names.agent_supervisor(jido))
        |> Enum.map(fn {_id, pid, _type, _modules} -> %{pid: pid} end),
        fn %{pid: pid} -> pid == server or activation_contains?(pid, server) end
      )

    assert :ok =
             DynamicSupervisor.terminate_child(
               Jido.Instance.Names.agent_supervisor(jido),
               activation
             )

    assert {:ok, restored} =
             Jido.start_agent(jido, Agent.definition(),
               id: ref.id,
               persistence: :inherit,
               persistence_mode: :restore
             )

    assert :ok = Server.await_ready(restored)
    restored_wait = JidokaTest.InferenceStream.waiting(restored)
    assert restored_wait.id == wait.id

    approval =
      Jido.Signal.new!("jido.ai.review.approved", review_match(restored_wait, "approved"),
        source: "/tests"
      )

    System.put_env("JIDOKA_TEST_WORK_5S4", "fixture-rotated")

    resume =
      Task.async(fn ->
        Server.call(restored, approval,
          timeout: 30_000,
          context: %{jido_ai_inference_client: Jidoka.Inference.Client}
        )
      end)

    assert_receive {:second_model_call, model_call}, 30_000
    send(model_call, :continue_model_call)

    assert {:ok, %Jido.AgentServer.TurnResult{status: :committed, turn_id: terminal_id}} =
             Task.await(resume, 30_000)

    refute terminal_id == request.id
    assert {:error, :not_found} = Jido.turn_result(jido, ref, request.id)
    assert {:ok, %{turn_id: ^terminal_id}} = Jido.turn_result(jido, ref, {:chain, request.id})
    assert {:ok, _status} = Server.quiesce(restored, timeout: 30_000)

    assert Enum.any?(Server.snapshot(restored).agent.state.session.thread.entries, fn entry ->
             entry.kind == :ai_message and entry.payload["role"] == "assistant" and
               entry.payload["content"] == "Approved result: 5"
           end)

    assert {:ok, records} = Jidoka.Inference.list_usage()

    assert Enum.map(records, &{&1.connection_id, &1.connection_version}) == [
             {"work", 1},
             {"work", 1}
           ]

    assert :ok = Jido.acknowledge_turn_result(jido, ref, terminal_id)
    assert {:error, :not_found} = Jido.turn_result(jido, ref, {:chain, request.id})
  end

  defp registry do
    Jido.Catalog.from_targets!(__MODULE__, :jidoka, %{
      {"jidoka/tests/ai-persistence-agent", 1} => Agent,
      {"jido.ai/agent", 1} => Jido.AI.Agent.Plugin,
      {"jido.ai/reasoning/react", 1} => Jido.AI.Reasoning.ReAct,
      {"jidoka/tests/tools/add", 1} => Add,
      {"jidoka/tests/schemas/ai-persistence-agent-state", 1} => Agent.definition().schema
    })
  end

  defp activation_contains?(root, server) do
    Enum.any?(Supervisor.which_children(root), fn {_id, pid, _type, _modules} -> pid == server end)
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
