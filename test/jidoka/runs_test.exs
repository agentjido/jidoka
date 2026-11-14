defmodule Jidoka.RunsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Runs.{BackgroundRun, RecoveryCoordinator, Run}

  test "a product run resumes after its Jido instance restarts and publishes once" do
    agent_id = "readiness-agent"
    create_agent!(agent_id)

    suffix = System.unique_integer([:positive])
    jido = :"jidoka_runs_test_#{suffix}"
    child_id = {:jidoka_runs_test, suffix}
    namespace = "jidoka/runs/test/#{suffix}"
    child = durable_jido_child(jido, namespace)

    start_supervised!(child, id: child_id)

    input = %{"reason" => "release-readiness"}

    assert {:ok,
            %Run{
              state: :waiting,
              next_wake_at_ms: 1_001,
              jido_run_id: durable_id
            } = waiting} =
             Jidoka.start_background_run(
               agent_id,
               :agent_readiness,
               %{reason: "release-readiness"},
               "readiness-1",
               jido: jido,
               now: 1_000
             )

    assert waiting.id == durable_id
    assert :ok = stop_supervised(child_id)
    start_supervised!(child, id: child_id)

    coordinator = start_coordinator!()

    assert {:ok, %{pending: 1, completed: 1, failed: 0, deferred: 0}} =
             RecoveryCoordinator.run_once(coordinator,
               jido: jido,
               now: 1_001,
               operation_timeout: 5_000
             )

    assert {:ok,
            %Run{
              id: run_id,
              state: :completed,
              published_at: published_at,
              outcome: %{
                "agent_id" => ^agent_id,
                "desired_state" => "disabled",
                "request" => ^input
              }
            }} = Jidoka.get_background_run(waiting.id, jido: jido, now: 1_001)

    assert {:ok, ref} = Jido.Durable.ref(jido, durable_id)
    assert {:ok, %{"agent_id" => ^agent_id}} = Jido.Durable.result(jido, ref)

    assert {:ok, %Run{id: ^run_id, published_at: ^published_at}} =
             Jidoka.start_background_run(
               agent_id,
               :agent_readiness,
               input,
               "readiness-1",
               jido: jido,
               now: 2_000
             )

    assert {:ok, %{pending: 0, completed: 0}} =
             RecoveryCoordinator.run_once(coordinator,
               jido: jido,
               now: 2_000,
               operation_timeout: 5_000
             )

    assert {:error, {:background_run_idempotency_conflict, ^run_id}} =
             Jidoka.start_background_run(
               agent_id,
               :agent_readiness,
               %{"reason" => "different"},
               "readiness-1",
               jido: jido,
               now: 2_000
             )
  end

  test "public commands reject missing Agents, unknown workflows, and invalid options" do
    assert {:error, :agent_not_found} =
             Jidoka.start_background_run(
               "missing-agent",
               :agent_readiness,
               %{},
               "missing"
             )

    create_agent!("valid-agent")

    assert {:error, :unsupported_background_workflow} =
             Jidoka.start_background_run(
               "valid-agent",
               :unknown,
               %{},
               "unknown"
             )

    assert {:error, :invalid_background_run_options} =
             Jidoka.start_background_run(
               "valid-agent",
               :agent_readiness,
               %{},
               "invalid-options",
               unknown: true
             )

    assert {:error, :background_run_not_found} =
             Jidoka.get_background_run(Ecto.UUID.generate())
  end

  test "a saved pending run starts after its Jido runtime becomes available" do
    agent_id = "deferred-readiness-agent"
    create_agent!(agent_id)

    suffix = System.unique_integer([:positive])
    jido = :"jidoka_runs_deferred_#{suffix}"
    idempotency_key = "deferred-readiness"

    assert {:error, {:background_run_deferred, run_id}} =
             Jidoka.start_background_run(
               agent_id,
               :agent_readiness,
               %{},
               idempotency_key,
               jido: jido,
               now: 5_000
             )

    assert {:ok, %Run{id: ^run_id, state: :pending}} =
             Jidoka.find_background_run(agent_id, idempotency_key)

    start_supervised!(durable_jido_child(jido, "jidoka/runs/deferred/#{suffix}"),
      id: {:jidoka_runs_deferred, suffix}
    )

    assert {:ok, %Run{id: ^run_id, state: :waiting, next_wake_at_ms: 5_001}} =
             Jidoka.start_background_run(
               agent_id,
               :agent_readiness,
               %{},
               idempotency_key,
               jido: jido,
               now: 5_000
             )

    assert {:ok, %Run{id: ^run_id, state: :completed}} =
             Jidoka.get_background_run(run_id, jido: jido, now: 5_001)
  end

  test "the product run schema contains no Jido execution bytes" do
    attributes =
      BackgroundRun
      |> Ash.Resource.Info.attributes()
      |> Enum.map(& &1.name)

    assert :jido_run_id in attributes
    refute :checkpoint in attributes
    refute :continuation in attributes
    refute :execution in attributes
    refute :result in attributes
  end

  test "a saved human decision resumes one named wait after restart" do
    agent_id = "approval-agent"
    create_agent!(agent_id)

    suffix = System.unique_integer([:positive])
    jido = :"jidoka_approval_test_#{suffix}"
    child_id = {:jidoka_approval_test, suffix}
    child = durable_jido_child(jido, "jidoka/approval/test/#{suffix}")
    start_supervised!(child, id: child_id)

    request = %{
      "prompt" => "Approve the Agent readiness report?",
      "details" => %{"report" => "weekly"}
    }

    assert {:ok, %Run{state: :waiting, next_wake_at_ms: nil} = waiting} =
             Jidoka.start_background_run(
               agent_id,
               :agent_approval,
               request,
               "approval-run-1",
               jido: jido,
               now: 1_000
             )

    assert {:ok, %{state: :pending, decision: nil}} =
             Jidoka.get_background_run_approval(waiting.id)

    assert {:ok, ref} = Jido.Durable.ref(jido, waiting.jido_run_id)

    assert {:ok, %{state: :waiting, waits: [wait]}} = Jido.Durable.status(jido, ref)
    assert "human_approval" in wait.path
    assert Enum.map(wait.options, & &1.name) == ["approved", "denied"]

    assert :ok = stop_supervised(child_id)

    evidence = %{"reviewer" => "operator-7", "ticket" => "change-42"}

    assert {:error, {:background_run_deferred, run_id}} =
             Jidoka.decide_background_run(
               waiting.id,
               :approved,
               "decision-1",
               evidence,
               jido: jido,
               now: 2_000
             )

    assert run_id == waiting.id

    assert {:ok,
            %{
              state: :decided,
              decision: :approved,
              decision_key: "decision-1",
              decision_data: ^evidence,
              signalled_at: nil
            }} = Jidoka.get_background_run_approval(waiting.id)

    assert {:error, {:background_run_decision_conflict, ^run_id}} =
             Jidoka.decide_background_run(
               waiting.id,
               :denied,
               "decision-2",
               %{"reviewer" => "operator-8"},
               jido: jido,
               now: 2_000
             )

    start_supervised!(child, id: child_id)
    coordinator = start_coordinator!()

    assert {:ok, %{pending: 1, completed: 1, failed: 0, deferred: 0}} =
             RecoveryCoordinator.run_once(coordinator,
               jido: jido,
               now: 2_000,
               operation_timeout: 5_000
             )

    assert {:ok,
            %Run{
              id: ^run_id,
              state: :completed,
              published_at: published_at,
              outcome: %{
                "agent_id" => ^agent_id,
                "status" => "approved",
                "decision_key" => "decision-1",
                "evidence" => ^evidence,
                "request" => ^request
              }
            }} = Jidoka.get_background_run(run_id, jido: jido, now: 2_000)

    assert {:ok, %{state: :decided, signalled_at: %DateTime{}}} =
             Jidoka.get_background_run_approval(run_id)

    assert {:ok, %{run: %Run{id: ^run_id, published_at: ^published_at}}} =
             Jidoka.decide_background_run(
               run_id,
               :approved,
               "decision-1",
               evidence,
               jido: jido,
               now: 3_000
             )

    assert {:error, {:background_run_decision_conflict, ^run_id}} =
             Jidoka.decide_background_run(
               run_id,
               :approved,
               "decision-1",
               %{"reviewer" => "different"},
               jido: jido,
               now: 3_000
             )

    assert {:ok, %{state: :completed, waits: []}} = Jido.Durable.status(jido, ref)

    assert {:ok, %Run{state: :waiting} = second_run} =
             Jidoka.start_background_run(
               agent_id,
               :agent_approval,
               request,
               "approval-run-2",
               jido: jido,
               now: 4_000
             )

    assert {:error, :background_run_decision_key_conflict} =
             Jidoka.decide_background_run(
               second_run.id,
               :approved,
               "decision-1",
               evidence,
               jido: jido,
               now: 4_000
             )
  end

  defp create_agent!(id) do
    document = JidokaTest.AgentDocuments.greeter(id, "Readiness Agent")
    assert {:ok, _agent} = Jidoka.create_agent(document)
  end

  defp durable_jido_child(jido, namespace) do
    {Jido, name: jido, namespace: namespace, persistence: Jidoka.Storage.checkpoint_adapter()}
  end

  defp start_coordinator! do
    name = :"runs_recovery_#{System.unique_integer([:positive])}"
    start_supervised!({RecoveryCoordinator, name: name, enabled: false})
    name
  end
end
