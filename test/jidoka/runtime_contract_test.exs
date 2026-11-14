defmodule Jidoka.RuntimeContractTest do
  use ExUnit.Case, async: false

  alias Jido.Signal
  alias Jidoka.Agents.{DerivedAgent, Lowerer, StoredAgent}
  alias Jidoka.Runtime
  alias JidokaTest.ScriptedJido

  setup do
    ScriptedJido.start_pool!()
  end

  test "validates Agent sets and runtime options before pool work" do
    enabled = agent("enabled")
    disabled = agent("disabled", enabled: false)

    assert {:error, {:invalid_derived_agent, :expected_agent_list}} =
             Runtime.reconcile(:invalid, jido: ScriptedJido)

    assert {:error, {:invalid_derived_agent, {:duplicate_agent_ids, ["enabled"]}}} =
             Runtime.reconcile([enabled, enabled], jido: ScriptedJido)

    assert {:error, {:invalid_derived_agent, {:agent_not_enabled, "disabled"}}} =
             Runtime.reconcile([disabled], jido: ScriptedJido)

    assert_runtime_error(Runtime.status(:invalid), :invalid_runtime_options)
    assert_runtime_error(Runtime.status([:not_a_keyword]), :invalid_runtime_options)
    assert_runtime_error(Runtime.status(timeout: 0), {:invalid_runtime_timeout, 0})
    assert_runtime_error(Runtime.status(on_step: :invalid), :invalid_runtime_step_callback)
    assert_runtime_error(Runtime.status(jido: self()), :pool_not_running)
  end

  test "observes live Agent states and contains malformed runtime replies" do
    enabled = agent("observed")
    disabled = agent("disabled", enabled: false)
    live = live_agent(enabled)
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    assert %{lifecycle: :running, running: true, state: %{"greetings" => 0}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent: %{live | state: :invalid}})

    assert %{
             lifecycle: :unavailable,
             materialized: true,
             running: true,
             error: {:runtime_unavailable, :invalid_live_agent}
           } = Runtime.observe(enabled, jido: ScriptedJido)

    conflicting = agent("observed", description: "Changed") |> live_agent()
    ScriptedJido.put(%{agent: conflicting})

    assert %{lifecycle: :unavailable, error: {:agent_definition_conflict, "observed"}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent: {:error, :offline}})

    assert %{
             lifecycle: :unavailable,
             running: false,
             error: {:runtime_unavailable, :offline}
           } =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent: :invalid})

    assert %{error: {:runtime_unavailable, :invalid_live_agent}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{resolve: {:error, :registry_failed}})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :registry_failed}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :registry_failed}} =
             Runtime.observe(disabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent_ref: {:error, :bad_ref}})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :bad_ref}} =
             Runtime.observe(enabled, jido: ScriptedJido)
  end

  test "dispatch normalizes Agent and Reply results" do
    agent = agent("dispatch")
    live = live_agent(agent)
    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/test")
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    result = turn_result(agent)

    snapshot =
      struct!(
        Jido.AgentServer.Snapshot,
        Map.take(
          Map.from_struct(result),
          [
            :agent_address,
            :agent_activation_id,
            :agent_revision,
            :persistence_revision,
            :durability
          ]
        )
        |> Map.put(:agent, live)
      )

    ScriptedJido.put(%{call: {:ok, result}, snapshot: snapshot})

    assert {:ok, %{"greetings" => 0}} =
             Runtime.dispatch(agent, signal, jido: ScriptedJido)

    for changes <- [%{agent_revision: 2}, %{agent_activation_id: "replacement"}] do
      ScriptedJido.put(%{snapshot: struct!(snapshot, changes)})

      assert_runtime_error(
        Runtime.dispatch(agent, signal, jido: ScriptedJido),
        :committed_result_unavailable
      )
    end

    reply_signal = Signal.new!("agent.reply", %{"answer" => 42}, source: "/test")
    ScriptedJido.put(%{call: {:ok, turn_result(agent, reply: reply_signal)}})

    assert {:ok, %{"answer" => 42}} = Runtime.dispatch(agent, signal, jido: ScriptedJido)

    ScriptedJido.put(%{call: {:error, :call_failed}})

    assert_runtime_error(
      Runtime.dispatch(agent, signal, jido: ScriptedJido),
      :call_failed
    )

    assert_runtime_error(Runtime.call(agent, :invalid, jido: ScriptedJido), :invalid_signal)

    disabled = agent("pending", enabled: false)

    assert {:error, {:agent_pending, "pending"}} =
             Runtime.call(disabled, signal, jido: ScriptedJido)
  end

  test "accepted terminal failures do not report a successful delivery" do
    agent = agent("failed-turn")
    live = live_agent(agent)
    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/test")
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    for status <- [:failed, :cancelled, :timed_out, :uncertain, :waiting] do
      ScriptedJido.put(%{call: {:ok, turn_result(agent, status: status, error: :failed_turn)}})
      assert_runtime_error(Runtime.dispatch(agent, signal, jido: ScriptedJido), :failed_turn)
    end
  end

  test "durable operation controls return process-neutral data" do
    agent = agent("operations")
    live = live_agent(agent)
    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/test")
    result = turn_result(agent, turn_id: "operation-turn", completed_at: 42)

    ScriptedJido.put(%{
      resolve: {:ok, self()},
      agent: live,
      turn_result: {:ok, result},
      acknowledge_turn_result: :ok,
      cancel_turn: :ok,
      submit: {:error, :rejected}
    })

    assert {:ok,
            %{
              "turn_id" => "operation-turn",
              "status" => "committed",
              "durability" => "durable",
              "completed_at_ms" => 42
            } = public_result} =
             Runtime.operation_result(agent, "operation-turn", jido: ScriptedJido)

    refute Enum.any?(Map.values(public_result), &is_pid/1)
    assert :ok = Runtime.cancel_operation(agent, "operation-turn", jido: ScriptedJido)

    disabled = agent("disabled-operation", enabled: false)
    ScriptedJido.put(%{agent: live_agent(disabled)})

    assert :ok =
             Runtime.cancel_operation(disabled, "operation-turn", jido: ScriptedJido)

    assert :ok =
             Runtime.acknowledge_operation_result(
               agent,
               "operation-turn",
               jido: ScriptedJido
             )

    ScriptedJido.put(%{agent: live})

    assert_runtime_error(
      Runtime.submit_operation(agent, signal, "operation-turn", jido: ScriptedJido),
      :rejected
    )
  end

  test "hibernate and thaw normalize lifecycle results" do
    agent = agent("lifecycle")
    live = live_agent(agent)
    assert :ok = Runtime.provision(agent, jido: ScriptedJido)
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live, hibernate: :ok})

    assert :ok = Runtime.thaw(agent, jido: ScriptedJido)
    assert :ok = Runtime.hibernate(agent, jido: ScriptedJido)

    ScriptedJido.put(%{
      resolve: {:ok, self()},
      agent: live,
      hibernate: {:error, :offline}
    })

    assert_runtime_error(Runtime.hibernate(agent, jido: ScriptedJido), :offline)

    ScriptedJido.put(%{hibernate: {:error, :closed}})
    assert_runtime_error(Runtime.hibernate(agent, jido: ScriptedJido), :closed)

    ScriptedJido.put(%{hibernate: :invalid})

    assert_runtime_error(
      Runtime.hibernate(agent, jido: ScriptedJido),
      {:invalid_deactivation_result, :invalid}
    )

    disabled = agent("disabled-lifecycle", enabled: false)
    assert {:error, :agent_must_be_enabled} = Runtime.hibernate(disabled, jido: ScriptedJido)
    assert {:error, :agent_must_be_enabled} = Runtime.thaw(disabled, jido: ScriptedJido)
  end

  test "reconcile handles list and callback failures without timing controls" do
    ScriptedJido.put(%{list_agents: :invalid})

    assert_runtime_error(
      Runtime.reconcile([], jido: ScriptedJido),
      {:invalid_agent_list, :invalid}
    )

    unexpected = agent("unexpected")
    assert :ok = Runtime.provision(unexpected, jido: ScriptedJido)

    ScriptedJido.put(%{
      list_agents: [{"unexpected", self()}],
      resolve: {:ok, self()},
      agent: live_agent(unexpected),
      hibernate: :ok
    })

    parent = self()

    assert :ok =
             Runtime.reconcile([],
               jido: ScriptedJido,
               on_step: fn step, id ->
                 send(parent, {step, id})
                 :ok
               end
             )

    assert_receive {:before_agent_stop, "unexpected"}
    assert_receive {:after_agent_stop, "unexpected"}

    for {callback, expected} <- [
          {fn _, _ -> :invalid end, {:invalid_runtime_step_result, :before_agent_stop, :invalid}},
          {fn _, _ -> raise "contained" end, :runtime_step_exception},
          {fn _, _ -> throw(:contained) end, :runtime_step_failure}
        ] do
      ScriptedJido.put(%{
        list_agents: [{"unexpected", self()}],
        resolve: {:ok, self()},
        agent: live_agent(unexpected)
      })

      assert {:error, {:runtime_unavailable, reason}} =
               Runtime.reconcile([], jido: ScriptedJido, on_step: callback)

      assert reason_matches?(reason, expected)
    end
  end

  test "definition preparation validates identity, policy, and live state" do
    source = agent("source")
    other = agent("other")

    assert {:error, :agent_identity_mismatch} =
             Runtime.prepare_definition(source, other, :preserve, jido: ScriptedJido)

    assert {:error, {:unsupported_agent_state_policy, :invalid}} =
             Runtime.prepare_definition(source, source, :invalid, jido: ScriptedJido)

    ScriptedJido.put(%{resolve: {:ok, self()}})

    assert_runtime_error(
      Runtime.prepare_definition(source, source, :preserve, jido: ScriptedJido),
      :agent_running
    )
  end

  test "observes passivated and absent durable Agents without starting them" do
    enabled = agent("passivated")
    disabled = agent("absent", enabled: false)
    ScriptedJido.put(%{resolve: {:error, :not_found}})
    assert :ok = Runtime.provision(enabled, jido: ScriptedJido)
    assert :ok = Runtime.provision(disabled, jido: ScriptedJido)

    assert %{lifecycle: :hibernated, materialized: true, running: false, error: nil} =
             Runtime.observe(enabled, jido: ScriptedJido)

    assert %{lifecycle: :absent, materialized: false, running: false, error: nil} =
             Runtime.observe(disabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent_ref: {:error, :bad_disabled_ref}})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :bad_disabled_ref}} =
             Runtime.observe(disabled, jido: ScriptedJido)
  end

  test "live definition checks normalize lookup and Agent failures" do
    agent = agent("live-errors")
    signal = Signal.new!("agent.greet", %{"message" => "Hello"}, source: "/test")

    ScriptedJido.put(%{resolve: {:error, :not_found}})
    assert_runtime_error(Runtime.dispatch(agent, signal, jido: ScriptedJido), :agent_not_running)

    ScriptedJido.put(%{resolve: {:error, :registry_failed}})
    assert_runtime_error(Runtime.dispatch(agent, signal, jido: ScriptedJido), :registry_failed)
    assert_runtime_error(Runtime.hibernate(agent, jido: ScriptedJido), :registry_failed)

    ScriptedJido.put(%{resolve: {:ok, self()}, agent: {:error, :agent_failed}})

    assert_runtime_error(
      Runtime.dispatch(agent, signal, jido: ScriptedJido),
      :agent_failed
    )

    ScriptedJido.put(%{agent: :invalid})

    assert_runtime_error(
      Runtime.dispatch(agent, signal, jido: ScriptedJido),
      {:invalid_live_agent, :invalid}
    )

    ScriptedJido.put(%{resolve: {:error, :not_found}})
    assert_runtime_error(Runtime.hibernate(agent, jido: ScriptedJido), :not_found)
  end

  test "materialization and reconciliation stop at deterministic boundary failures" do
    eager = agent("eager", activation: :eager)
    assert :ok = Runtime.provision(eager, jido: ScriptedJido)

    ScriptedJido.put(%{status: {:error, :offline}})
    assert_runtime_error(Runtime.materialize(eager, jido: ScriptedJido), :offline)
    assert_runtime_error(Runtime.thaw(eager, jido: ScriptedJido), :offline)

    ScriptedJido.put(%{
      status: {:error, :offline},
      list_agents: []
    })

    assert_runtime_error(Runtime.reconcile([eager], jido: ScriptedJido), :offline)

    ScriptedJido.put(%{
      status: fn ref, _timeout -> Jido.AgentServer.Status.passivated(ref, 0, 0, nil) end,
      list_agents: {:error, :registry_failed}
    })

    assert_runtime_error(Runtime.reconcile([eager], jido: ScriptedJido), :registry_failed)
  end

  test "runtime task failures are contained and timeout exits stay classified" do
    agent = agent("task-failures")

    for {operation, expected} <- [
          {fn _ref -> raise "offline" end, :runtime_unavailable},
          {fn _ref -> throw(:offline) end, :runtime_unavailable},
          {fn _ref -> exit(:offline) end, :runtime_unavailable},
          {fn _ref -> exit({:timeout, :lookup}) end, :timeout}
        ] do
      ScriptedJido.put(%{resolve: operation})
      result = Runtime.observe(agent, jido: ScriptedJido)
      assert result.lifecycle == :unavailable
      assert nested_reason?(result.error, expected)
    end
  end

  test "native activation and definition replacement contain contract failures" do
    agent = agent("start-failures")
    ScriptedJido.put(%{resolve: {:error, :not_found}})
    assert :ok = Runtime.provision(agent, jido: ScriptedJido)
    ScriptedJido.put(%{activate_agent: {:error, :start_failed}})

    assert_runtime_error(Runtime.materialize(agent, jido: ScriptedJido), :start_failed)

    ScriptedJido.put(%{activate_agent: :invalid})

    assert_runtime_error(
      Runtime.materialize(agent, jido: ScriptedJido),
      {:invalid_start_result, :invalid}
    )

    ScriptedJido.put(%{replace_agent: {:error, :definition_conflict}})

    assert_runtime_error(
      Runtime.prepare_definition(agent, agent, :preserve, jido: ScriptedJido),
      :definition_conflict
    )

    ScriptedJido.put(%{replace_agent: :invalid})

    assert_runtime_error(
      Runtime.prepare_definition(agent, agent, :preserve, jido: ScriptedJido),
      {:invalid_definition_replace_result, :invalid}
    )
  end

  test "runtime source does not read or prepare Jido checkpoints" do
    source = File.read!(Path.expand("../../lib/jidoka/runtime.ex", __DIR__))

    refute source =~ "Jido.Persistence"
    refute source =~ "prepare_checkpoint"
    refute source =~ "save_agent_address"
    refute source =~ "load_agent_address"
  end

  defp agent(id, opts \\ []) do
    enabled = Keyword.get(opts, :enabled, true)
    activation = Keyword.get(opts, :activation, :lazy)
    description = Keyword.get(opts, :description)
    document = JidokaTest.AgentDocuments.greeter(id, String.capitalize(id))

    document =
      if description do
        document
        |> Map.put("description", description)
        |> put_in(["definition", "definition", "description"], description)
      else
        document
      end

    {:ok, lowered} = Lowerer.lower(document)
    stored = StoredAgent.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: enabled})
    {:ok, runtime_input} = DerivedAgent.runtime_input(derived)
    runtime_input
  end

  defp turn_result(agent, attrs \\ []) do
    {:ok, address} = Jido.Agent.Address.new(namespace: "jidoka/test/scripted", id: agent.id)

    struct!(
      Jido.AgentServer.TurnResult,
      [
        turn_id: "test-turn",
        agent_address: address,
        agent_activation_id: "test-activation",
        status: :committed,
        durability: :durable,
        agent_revision: 1,
        persistence_revision: 1
      ] ++ attrs
    )
  end

  defp live_agent(agent) do
    {:ok, live} = Jido.Agent.instantiate(agent.jido_definition, id: agent.id)
    live
  end

  defp assert_runtime_error({:error, {:runtime_unavailable, reason}}, expected) do
    assert reason_matches?(reason, expected)
  end

  defp reason_matches?({kind, _step, _detail}, kind) when is_atom(kind), do: true
  defp reason_matches?({kind, _step, _class, _detail}, kind) when is_atom(kind), do: true
  defp reason_matches?(reason, expected), do: reason == expected

  defp nested_reason?({:runtime_unavailable, _reason}, :runtime_unavailable), do: true

  defp nested_reason?({:runtime_unavailable, reason}, expected),
    do: nested_reason?(reason, expected)

  defp nested_reason?({expected, _detail}, expected), do: true
  defp nested_reason?(reason, expected), do: reason == expected
end
