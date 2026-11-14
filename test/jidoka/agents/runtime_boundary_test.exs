defmodule Jidoka.Agents.RuntimeBoundaryTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Agents.{Lowerer, StoredAgent}
  alias Jidoka.Capabilities
  alias Jidoka.Capabilities.SkillSource
  alias JidokaTest.{AgentDocuments, ScriptedJido}

  setup do
    ScriptedJido.start_pool!()
  end

  test "create, enable, list, get, and call use the selected runtime boundary" do
    id = "scripted"
    document = AgentDocuments.greeter(id, "Scripted")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, created} = Agents.create_and_enable(document, jido: ScriptedJido)
    assert created.id == id
    assert created.status == :running
    assert created.runtime.state["greetings"] == 0

    assert {:ok, [listed]} = Agents.list(jido: ScriptedJido)
    assert listed.id == id

    assert {:ok, fetched} = Agents.get(id, jido: ScriptedJido)
    assert fetched.status == :running

    ScriptedJido.put(%{call: {:ok, turn_result(id, live.state.data)}})

    assert {:ok, %{"greetings" => 0}} =
             Agents.call(id, "agent.greet", %{"message" => "Hello"}, jido: ScriptedJido)
  end

  test "deliver keeps the incoming Signal envelope across the Agent boundary" do
    id = "scripted-delivery"
    document = AgentDocuments.greeter(id, "Scripted Delivery")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, _agent} = Agents.create_and_enable(document, jido: ScriptedJido)

    signal =
      Signal.new!("agent.greet", %{"message" => "Hello"},
        id: "event-123",
        source: "/external/source",
        subject: "customer/42",
        extensions: %{"traceid" => "trace-123"}
      )

    parent = self()

    ScriptedJido.put(%{
      call: fn _ref, delivered, _opts ->
        send(parent, {:delivered, delivered})
        {:ok, turn_result(id, live.state.data)}
      end
    })

    assert {:ok, %{"greetings" => 0}} =
             Agents.deliver(id, signal, jido: ScriptedJido)

    assert_receive {:delivered, delivered}
    assert delivered.id == signal.id
    assert delivered.source == signal.source
    assert delivered.subject == signal.subject
    assert delivered.extensions == signal.extensions
    assert delivered.data == %{message: "Hello"}
  end

  test "call and deliver report the same disabled state" do
    id = "disabled-delivery"
    document = AgentDocuments.greeter(id, "Disabled delivery")
    assert {:ok, _agent} = Agents.create(document, jido: ScriptedJido)

    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/tests")

    assert {:error, :agent_disabled} =
             Agents.call(id, "agent.greet", %{"message" => "Hello"}, jido: ScriptedJido)

    assert {:error, :agent_disabled} = Agents.deliver(id, signal, jido: ScriptedJido)
  end

  test "a direct Agent call receives its selected Jido AI Skills" do
    id = "scripted-skill"

    assert {:ok, document} =
             Capabilities.instantiate_agent("jidoka/agents/react", %{
               id: id,
               capabilities: ["skills/web-browsing"]
             })

    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, _agent} = Agents.create_and_enable(document, jido: ScriptedJido)

    parent = self()
    reply_signal = Signal.new!("jido.ai.response", %{"output" => "ok"}, source: "/test")

    ScriptedJido.put(%{
      call: fn _ref, _signal, opts ->
        send(parent, {:call_context, opts[:context]})
        {:ok, turn_result(id, reply_signal.data)}
      end
    })

    assert {:ok, %{"output" => "ok"}} =
             Agents.call(
               id,
               "jido.ai.request",
               %{"input" => "Browse", "stream" => false},
               jido: ScriptedJido,
               context: %{request_id: "request-1"}
             )

    assert_receive {:call_context,
                    %{
                      request_id: "request-1",
                      jido_ai_tool_sources: [
                        {SkillSource, %{names: ["web-browsing"]}}
                      ]
                    }}
  end

  test "hibernate, thaw, disable, and archive keep stored intent explicit" do
    id = "lifecycle-scripted"
    document = AgentDocuments.greeter(id, "Lifecycle")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, _agent} = Agents.create_and_enable(document, jido: ScriptedJido)
    assert {:ok, %{status: :hibernated}} = Agents.hibernate(id, jido: ScriptedJido)
    assert {:ok, %{status: :running}} = Agents.thaw(id, jido: ScriptedJido)

    ScriptedJido.put(%{
      hibernate: fn _ref, _opts ->
        ScriptedJido.put(%{resolve: {:error, :not_found}, list_agents: []})
        :ok
      end
    })

    assert {:ok, disabled} = Agents.disable(id, jido: ScriptedJido)
    assert disabled.status == :saved
    refute disabled.stored.enabled

    assert :ok = Agents.archive(id, jido: ScriptedJido)
    assert {:error, :agent_not_found} = Agents.get(id, jido: ScriptedJido)
  end

  test "activation changes and reconciliation work through a scripted live Agent" do
    id = "activation-scripted"
    document = AgentDocuments.greeter(id, "Activation")

    assert {:ok, saved} = Agents.create(document, jido: ScriptedJido)
    assert saved.stored.activation == :lazy

    assert {:ok, eager} = Agents.set_activation(id, :eager, jido: ScriptedJido)
    assert eager.stored.activation == :eager
    assert eager.status == :saved

    live = live_agent(document, activation: :eager)
    configure_live(id, live)

    assert {:ok, enabled} = Agents.enable(id, jido: ScriptedJido)
    assert enabled.status == :running
    assert :ok = Agents.reconcile(jido: ScriptedJido)

    assert {:error, :agent_must_be_disabled} =
             Agents.set_activation(id, :lazy, jido: ScriptedJido)
  end

  test "runtime failures are returned with committed Agent state" do
    id = "runtime-failure"
    document = AgentDocuments.greeter(id, "Runtime Failure")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, _created} = Agents.create(document, jido: ScriptedJido)
    ScriptedJido.put(%{list_agents: {:error, :registry_failed}})

    assert {:error, {:agent_enabled_but_not_materialized, ^id, _reason}} =
             Agents.enable(id, jido: ScriptedJido)

    assert {:ok, stored} = Jidoka.Agents.Store.get(id)
    assert stored.enabled
  end

  test "public views contain disabled live membership and atom runtime errors" do
    id = "view-errors"
    document = AgentDocuments.greeter(id, "View Errors")
    live = live_agent(document)

    assert {:ok, _created} = Agents.create(document, jido: ScriptedJido)
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    assert {:ok, disabled_live} = Agents.get(id, jido: ScriptedJido)
    assert disabled_live.status == :unavailable
    assert disabled_live.runtime.error == %{"code" => "agent_disabled_member"}

    ScriptedJido.put(%{agent: {:error, :offline}})
    assert {:ok, unavailable} = Agents.get(id, jido: ScriptedJido)
    assert unavailable.runtime.error == %{"code" => "runtime_unavailable"}
  end

  defp turn_result(id, data) do
    {:ok, address} = ScriptedJido.agent_address(id)

    %Jido.AgentServer.TurnResult{
      turn_id: "test-turn",
      agent_address: address,
      agent_activation_id: "test-activation",
      status: :committed,
      durability: :durable,
      agent_revision: 1,
      persistence_revision: 1,
      reply: Signal.new!("agent.reply", data, source: "/tests")
    }
  end

  defp configure_live(id, live) do
    {:ok, ref} = ScriptedJido.agent_address(id)

    ScriptedJido.put(%{
      durable: %{ref => {live, 0, 0, nil}},
      resolve: {:ok, self()},
      agent: live,
      list_agents: [{id, self()}],
      hibernate: :ok
    })
  end

  defp live_agent(document, opts \\ []) do
    activation = Keyword.get(opts, :activation, :lazy)
    {:ok, lowered} = Lowerer.lower(document, activation: activation)
    stored = StoredAgent.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    {:ok, live} = Jido.Agent.instantiate(derived.jido_definition, id: derived.id)
    live
  end
end
