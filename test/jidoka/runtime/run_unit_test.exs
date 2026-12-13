defmodule Jidoka.Runtime.RunUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jido.{Agent, AgentServer, Session, Signal}
  alias Jido.AgentServer.{Pending, Status}
  alias Jido.Persistence.{Config, Store}
  alias Jidoka.{Agents, Inference, Storage}
  alias Jidoka.Runtime.{Run, SessionStore}
  alias JidokaTest.Agents.AISessionAgent

  @moduletag :unit
  @agent "ai-session"
  @turn "bound-turn"
  @model "openai:gpt-5-mini"
  @ref {"work", 1}
  @adapter {Jido.Persistence.ETS, [table: :host_reservation]}

  setup do
    JidokaTest.InferenceStream.install_connections!()
    :ok
  end

  test "host inputs cannot supply credentials, route choices or ambiguous keys" do
    signal = Signal.new!("jido.ai.request", %{input: "hi"}, source: "/fixture")
    assert {:error, :invalid_agent_id} = Jidoka.run("", signal)
    assert {:error, :invalid_run_request} = Jidoka.run(@agent, "")
    assert {:error, :invalid_run_request} = Jidoka.run(@agent, <<255>>)
    assert {:error, :invalid_run_request} = Jidoka.run(@agent, signal, turn_id: "other")

    for key <- [:connection, "connection_id", :jido_ai_inference_binding] do
      assert {:error, :invalid_run_request} =
               Jidoka.run(@agent, put_in(signal.data[key], "other"))
    end

    for data <- [%{"a" => 0, a: 1}, %{input: [self()]}, %{1 => "x"}] do
      assert {:error, :invalid_run_request} = Run.digest(%{signal | data: data})
    end

    assert {:ok, digest} = Run.digest(%{signal | data: %{input: [%{a: 1, b: true}]}})
    assert {:ok, ^digest} = Run.digest(%{signal | data: %{"input" => [%{"b" => true, "a" => 1}]}})
    definition = Agent.definition(AISessionAgent)
    assert :ok = Run.check_route(definition, signal, host_run: :text)
    assert :ok = Run.check_route(definition, signal, host_run: :signal)

    assert {:error, :unsupported_run_route} =
             Run.check_route(definition, %{signal | type: "custom"}, host_run: :signal)
  end

  test "bound calls cannot use supplied transport or account options and report errors to the same account" do
    assert {:ok, context} =
             Inference.bind_context(@agent, 1, %{jido_ai_inference_binding: {"other", 7}})

    assert context.jido_ai_inference_binding == @ref
    assert {:error, :inference_connection_unavailable} = Inference.bind_context(@agent, 2, %{})
    assert {:ok, %{}} = Inference.bind_context("direct", 1, %{})

    assert {:error, :inference_connection_denied} =
             Inference.Client.stream_text("other", "hi", [], @ref)

    assert {:error, :inference_connection_denied} =
             Inference.Client.generate_text(@model, "hi", [api_key: "override"], @ref)

    assert {:error, :inference_connection_unavailable} =
             Inference.Client.generate_text(@model, "hi", [], {"work", 2})

    expect(Ash, :create, 2, fn _, attrs, _ ->
      assert %{connection_id: "work", connection_version: 1, status: :error} = attrs
      refute inspect(attrs) =~ "fixture-work"
      {:ok, attrs}
    end)

    expect(ReqLLM, :generate_text, fn @model, "hi", opts ->
      assert opts[:api_key] == "fixture-work"
      {:error, :timeout}
    end)

    assert {:error, :timeout} = Inference.Client.generate_text(@model, "hi", [], @ref)
    System.put_env("JIDOKA_TEST_WORK_5S4", "rotated")

    expect(ReqLLM, :stream_text, fn @model, "hi", opts ->
      assert opts[:api_key] == "rotated"
      {:error, :offline}
    end)

    assert {:error, :offline} = Inference.Client.stream_text(@model, "hi", [], @ref)
  end

  test "only the reserved revision and account can cross the dispatch boundary" do
    start_supervised!(Jido.Persistence.ETS)
    stub(Storage, :checkpoint_adapter, fn -> @adapter end)

    stub(Storage, :compare_and_swap_checkpoints, fn store, [{key, expected, bytes}] ->
      Store.compare_and_swap(store, key, expected, bytes)
    end)

    signal =
      Signal.new!("jido.ai.request", %{input: "hi", stream: false},
        source: "/jidoka/run",
        id: @turn
      )

    session = Session.new(id: SessionStore.headless_id(@agent, @turn))
    assert {:ok, write} = SessionStore.prepare(@agent, session, @turn)
    assert {:ok, hash} = Run.digest(signal)

    assert {:ok, reserved} =
             SessionStore.reserve_run(write, @turn, hash, 1, %{"id" => "work", "version" => 1})

    assert {:error, :busy} = SessionStore.reserve_run(write, @turn, hash, 1)
    assert {:error, :turn_conflict} = SessionStore.headless_request(@agent, @turn, "other")
    assert {:error, {:turn_outcome_unknown, @turn}} = SessionStore.headless_outcome(@agent, @turn)
    address = Agent.Address.new!(namespace: "test", id: @agent)
    stub(Jido, :agent_address, fn _, @agent -> {:ok, address} end)
    stub(Jido, :turn_result, fn _, _, {:chain, @turn} -> {:error, :not_found} end)
    expect(Agents, :runtime_revision, fn @agent -> {:ok, %{definition_version: 2}} end)
    assert {:error, {:agent_stream_conflict, 2}} = Jidoka.run(@agent, "hi", turn_id: @turn)
    stub(Agents, :runtime_revision, fn @agent -> {:ok, %{definition_version: 1}} end)
    stub(Agents, :load_definition, fn @agent, 1 -> {:ok, Agent.definition(AISessionAgent)} end)

    stub(Jido.Persistence, :load_agent_with_revision, fn _, _, _, _ ->
      {:ok, %Agent{name: "AI", metadata: %{"jidoka_runtime_definition_version" => 1}}, 1}
    end)

    stub(Jido, :activate_agent, fn _, _ -> {:ok, self()} end)

    stub(AgentServer, :status, fn _ ->
      struct(Status, work_state: :idle, queue_depth: 0, admission: :open)
    end)

    Application.put_env(:jidoka, :inference_bindings, %{@agent => %{1 => {"personal", 2}}})
    assert {:error, :inference_connection_changed} = Jidoka.run(@agent, "hi", turn_id: @turn)
    Application.put_env(:jidoka, :inference_bindings, %{@agent => %{1 => @ref}})
    pending = %Pending{turn_id: @turn, request_id: "pending"}

    expect(Jido, :submit, fn _, _, _, opts ->
      assert opts[:context].jido_ai_inference_binding == @ref
      pending
    end)

    expect(AgentServer, :await, fn ^pending, _ -> {:error, :timeout} end)
    expect(AgentServer, :abandon, fn ^pending -> :ok end)
    assert {:error, {:turn_outcome_unknown, @turn}} = Jidoka.run(@agent, "hi", turn_id: @turn)
    assert {:error, :busy} = SessionStore.begin_submission(reserved, @turn)
    assert {:error, {:turn_outcome_unknown, @turn}} = Jidoka.run(@agent, "hi", turn_id: @turn)
    assert {:ok, config} = Config.open(@adapter)
    assert {:ok, bytes, _} = Store.read(config.store, "jidoka:runtime:session:v1:" <> session.id)
    refute bytes =~ "fixture-work"
  end
end
