defmodule Jidoka.RuntimeContractTest do
  use ExUnit.Case, async: false

  alias Jido.Signal
  alias Jidoka.Actors.{Lowerer, StoredActor}
  alias Jidoka.Runtime
  alias JidokaTest.ScriptedJido

  setup do
    ScriptedJido.start_pool!()
  end

  test "validates Actor sets and runtime options before pool work" do
    enabled = actor("enabled")
    disabled = actor("disabled", enabled: false)

    assert {:error, {:invalid_derived_actor, :expected_actor_list}} =
             Runtime.reconcile(:invalid, jido: ScriptedJido)

    assert {:error, {:invalid_derived_actor, {:duplicate_actor_ids, ["enabled"]}}} =
             Runtime.reconcile([enabled, enabled], jido: ScriptedJido)

    assert {:error, {:invalid_derived_actor, {:actor_not_enabled, "disabled"}}} =
             Runtime.reconcile([disabled], jido: ScriptedJido)

    assert_runtime_error(Runtime.status(:invalid), :invalid_runtime_options)
    assert_runtime_error(Runtime.status([:not_a_keyword]), :invalid_runtime_options)
    assert_runtime_error(Runtime.status(timeout: 0), {:invalid_runtime_timeout, 0})
    assert_runtime_error(Runtime.status(on_step: :invalid), :invalid_runtime_step_callback)
    assert_runtime_error(Runtime.status(jido: self()), :pool_not_running)
  end

  test "observes live Actor states and contains malformed runtime replies" do
    enabled = actor("observed")
    disabled = actor("disabled", enabled: false)
    live = live_agent(enabled)
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    assert %{lifecycle: :running, running: true, state: %{"greetings" => 0}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent: %{live | state: :invalid}})

    assert %{
             lifecycle: :unavailable,
             materialized: true,
             running: true,
             error: {:runtime_unavailable, :invalid_live_actor}
           } = Runtime.observe(enabled, jido: ScriptedJido)

    conflicting = actor("observed", description: "Changed") |> live_agent()
    ScriptedJido.put(%{agent: conflicting})

    assert %{lifecycle: :unavailable, error: {:actor_definition_conflict, "observed"}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent: {:error, :offline}})

    assert %{lifecycle: :unavailable, running: false, error: :offline} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent: :invalid})

    assert %{error: {:runtime_unavailable, :invalid_live_actor}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    ScriptedJido.put(%{resolve: {:error, :registry_failed}})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :registry_failed}} =
             Runtime.observe(enabled, jido: ScriptedJido)

    assert %{lifecycle: :unavailable, error: :registry_failed} =
             Runtime.observe(disabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent_ref: {:error, :bad_ref}})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :bad_ref}} =
             Runtime.observe(enabled, jido: ScriptedJido)
  end

  test "dispatch normalizes Agent and Reply results" do
    actor = actor("dispatch")
    live = live_agent(actor)
    signal = Signal.new!("actor.greet", %{"message" => "Hello"}, source: "/test")
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    ScriptedJido.put(%{call: {:ok, live, []}})
    assert {:ok, ^live} = Runtime.dispatch(actor, signal, jido: ScriptedJido)

    reply_signal = Signal.new!("actor.reply", %{"answer" => 42}, source: "/test")
    reply = %Jido.Agent.Directive.Reply{signal: reply_signal}
    ScriptedJido.put(%{call: {:ok, live, [reply]}})

    assert {:ok, %{"answer" => 42}} = Runtime.dispatch(actor, signal, jido: ScriptedJido)

    ScriptedJido.put(%{call: {:error, :call_failed}})
    assert {:error, :call_failed} = Runtime.dispatch(actor, signal, jido: ScriptedJido)

    assert_runtime_error(Runtime.call(actor, :invalid, jido: ScriptedJido), :invalid_signal)

    disabled = actor("pending", enabled: false)

    assert {:error, {:actor_pending, "pending"}} =
             Runtime.call(disabled, signal, jido: ScriptedJido)
  end

  test "hibernate and thaw normalize lifecycle results" do
    actor = actor("lifecycle")
    live = live_agent(actor)
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live, hibernate: :ok})

    assert :ok = Runtime.thaw(actor, jido: ScriptedJido)
    assert :ok = Runtime.hibernate(actor, jido: ScriptedJido)

    ScriptedJido.put(%{hibernate: {:error, %{reason: :disk, resumable?: false}}})

    assert_runtime_error(
      Runtime.hibernate(actor, jido: ScriptedJido),
      {:indeterminate, :disk}
    )

    ScriptedJido.put(%{hibernate: {:error, %{reason: :offline}}})
    assert_runtime_error(Runtime.hibernate(actor, jido: ScriptedJido), :offline)

    ScriptedJido.put(%{hibernate: {:error, :closed}})
    assert_runtime_error(Runtime.hibernate(actor, jido: ScriptedJido), :closed)

    ScriptedJido.put(%{hibernate: :invalid})

    assert_runtime_error(
      Runtime.hibernate(actor, jido: ScriptedJido),
      {:invalid_hibernate_result, :invalid}
    )

    disabled = actor("disabled-lifecycle", enabled: false)
    assert {:error, :actor_must_be_enabled} = Runtime.hibernate(disabled, jido: ScriptedJido)
    assert {:error, :actor_must_be_enabled} = Runtime.thaw(disabled, jido: ScriptedJido)
  end

  test "reconcile handles list and callback failures without timing controls" do
    ScriptedJido.put(%{list_agents: :invalid})

    assert_runtime_error(
      Runtime.reconcile([], jido: ScriptedJido),
      {:invalid_agent_list, :invalid}
    )

    ScriptedJido.put(%{
      list_agents: [{"unexpected", self()}],
      resolve: {:ok, self()},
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
      assert {:error, {:runtime_unavailable, reason}} =
               Runtime.reconcile([], jido: ScriptedJido, on_step: callback)

      assert reason_matches?(reason, expected)
    end
  end

  test "definition preparation validates identity, policy, and live state" do
    source = actor("source")
    other = actor("other")

    assert {:error, :actor_identity_mismatch} =
             Runtime.prepare_definition(source, other, :preserve, jido: ScriptedJido)

    assert {:error, {:unsupported_actor_state_policy, :invalid}} =
             Runtime.prepare_definition(source, source, :invalid, jido: ScriptedJido)

    ScriptedJido.put(%{resolve: {:ok, self()}})

    assert {:error, :actor_must_be_inactive} =
             Runtime.prepare_definition(source, source, :preserve, jido: ScriptedJido)
  end

  test "observes absent and dormant Actors without starting them" do
    enabled = actor("dormant")
    disabled = actor("absent", enabled: false)
    ScriptedJido.put(%{resolve: {:error, :not_found}})

    assert %{lifecycle: :dormant, materialized: true, running: false, error: nil} =
             Runtime.observe(enabled, jido: ScriptedJido)

    assert %{lifecycle: :absent, materialized: false, running: false, error: nil} =
             Runtime.observe(disabled, jido: ScriptedJido)

    ScriptedJido.put(%{agent_ref: {:error, :bad_disabled_ref}})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, :bad_disabled_ref}} =
             Runtime.observe(disabled, jido: ScriptedJido)
  end

  test "live definition checks normalize lookup and Agent failures" do
    actor = actor("live-errors")
    signal = Signal.new!("actor.greet", %{"message" => "Hello"}, source: "/test")

    ScriptedJido.put(%{resolve: {:error, :not_found}})
    assert_runtime_error(Runtime.dispatch(actor, signal, jido: ScriptedJido), :actor_not_running)

    ScriptedJido.put(%{resolve: {:error, :registry_failed}})
    assert_runtime_error(Runtime.dispatch(actor, signal, jido: ScriptedJido), :registry_failed)
    assert_runtime_error(Runtime.hibernate(actor, jido: ScriptedJido), :registry_failed)

    ScriptedJido.put(%{resolve: {:ok, self()}, agent: {:error, :agent_failed}})
    assert {:error, :agent_failed} = Runtime.dispatch(actor, signal, jido: ScriptedJido)

    ScriptedJido.put(%{agent: :invalid})

    assert_runtime_error(
      Runtime.dispatch(actor, signal, jido: ScriptedJido),
      {:invalid_live_actor, :invalid}
    )

    ScriptedJido.put(%{resolve: {:error, :not_found}})
    assert :ok = Runtime.hibernate(actor, jido: ScriptedJido)
  end

  test "materialization and reconciliation stop at deterministic boundary failures" do
    eager = actor("eager", activation: :eager)

    ScriptedJido.put(%{resolve: {:error, :offline}})
    assert_runtime_error(Runtime.materialize(eager, jido: ScriptedJido), :offline)
    assert_runtime_error(Runtime.thaw(eager, jido: ScriptedJido), :offline)

    ScriptedJido.put(%{
      resolve: fn _ref -> ScriptedJido.next(:resolve_sequence, {:error, :offline}) end,
      resolve_sequence: [{:error, :not_found}, {:error, :offline}],
      list_agents: []
    })

    assert_runtime_error(Runtime.reconcile([eager], jido: ScriptedJido), :offline)

    ScriptedJido.put(%{
      resolve_sequence: [{:error, :not_found}],
      list_agents: {:error, :registry_failed}
    })

    assert_runtime_error(Runtime.reconcile([eager], jido: ScriptedJido), :registry_failed)
  end

  test "runtime task failures are contained and timeout exits stay classified" do
    actor = actor("task-failures")

    for {operation, expected} <- [
          {fn _ref -> raise "offline" end, :runtime_unavailable},
          {fn _ref -> throw(:offline) end, :runtime_unavailable},
          {fn _ref -> exit(:offline) end, :runtime_unavailable},
          {fn _ref -> exit({:timeout, :lookup}) end, :timeout}
        ] do
      ScriptedJido.put(%{resolve: operation})
      result = Runtime.observe(actor, jido: ScriptedJido)
      assert result.lifecycle == :unavailable
      assert nested_reason?(result.error, expected)
    end
  end

  test "inactive starts normalize persistence and start contract failures" do
    actor = actor("start-failures")
    ScriptedJido.put(%{resolve: {:error, :not_found}, start_agent: {:error, :start_failed}})

    assert_runtime_error(Runtime.materialize(actor, jido: ScriptedJido), :start_failed)

    ScriptedJido.put(%{start_agent: :invalid})

    assert_runtime_error(
      Runtime.materialize(actor, jido: ScriptedJido),
      {:invalid_start_result, :invalid}
    )

    ScriptedJido.put(%{persistence: :invalid})

    assert %{lifecycle: :unavailable, error: {:runtime_unavailable, _reason}} =
             Runtime.observe(actor, jido: ScriptedJido)

    assert_runtime_error(
      Runtime.materialize(actor, jido: ScriptedJido),
      {:invalid_persistence_adapter, :invalid}
    )

    assert_runtime_error(
      Runtime.prepare_definition(actor, actor, :preserve, jido: ScriptedJido),
      {:invalid_persistence_adapter, :invalid}
    )

    ScriptedJido.put(%{resolve: {:error, :offline}, persistence: nil})

    assert_runtime_error(
      Runtime.prepare_definition(actor, actor, :preserve, jido: ScriptedJido),
      :offline
    )
  end

  defp actor(id, opts \\ []) do
    enabled = Keyword.get(opts, :enabled, true)
    activation = Keyword.get(opts, :activation, :lazy)
    description = Keyword.get(opts, :description)
    document = JidokaTest.ActorDocuments.greeter(id, String.capitalize(id))

    document =
      if description do
        document
        |> Map.put("description", description)
        |> put_in(["definition", "definition", "description"], description)
      else
        document
      end

    {:ok, lowered} = Lowerer.lower(document)
    stored = StoredActor.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: enabled})
    derived
  end

  defp live_agent(actor) do
    {:ok, live} = Jido.Agent.instantiate(actor.jido_definition, id: actor.id)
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
