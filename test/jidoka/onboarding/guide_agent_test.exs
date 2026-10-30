defmodule Jidoka.Onboarding.GuideAgentTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Jidoka.Onboarding.{GuideAgent, Snapshot}

  describe "snapshot reconciliation" do
    test "derives the FSM scene without becoming the durable source of truth" do
      assert {:ok, idle} = GuideAgent.from_snapshot(snapshot(:welcome))
      assert idle.state == guide_state(:idle)

      assert {:ok, scanning} =
               GuideAgent.from_snapshot(snapshot(:welcome, started_at: DateTime.utc_now()))

      assert scanning.state.fsm.current == :scanning

      assert {:ok, owner_registration} =
               GuideAgent.from_snapshot(snapshot(:owner_required, started_at: DateTime.utc_now()))

      assert owner_registration.state.fsm.current == :owner_registration

      assert {:ok, connection_setup} =
               GuideAgent.from_snapshot(
                 snapshot(:connection_required, started_at: DateTime.utc_now())
               )

      assert connection_setup.state.fsm.current == :connection_setup

      assert {:ok, model_verification} =
               GuideAgent.from_snapshot(snapshot(:provisioning, started_at: DateTime.utc_now()))

      assert model_verification.state.fsm.current == :model_verification

      assert {:ok, ready} =
               GuideAgent.from_snapshot(snapshot(:complete, started_at: DateTime.utc_now()))

      assert ready.state.fsm.current == :ready
    end
  end

  describe "FSM transitions" do
    test "moves through scan, verification, and completion scenes" do
      assert {:ok, idle} = GuideAgent.from_snapshot(snapshot(:welcome))

      assert {:ok, scanning, []} = GuideAgent.transition(idle, :scan_started)
      assert scanning.state.fsm.current == :scanning
      assert scanning.state.activity == :scanning

      assert {:ok, verifying, []} =
               GuideAgent.transition(scanning, :scan_succeeded, %{phase: :provisioning})

      assert verifying.state.fsm.current == :model_verification
      assert verifying.state.activity == :idle

      assert {:ok, finishing, []} = GuideAgent.transition(verifying, :finish_started)
      assert finishing.state.fsm.current == :model_verification
      assert finishing.state.activity == :finishing

      assert {:ok, ready, []} = GuideAgent.transition(finishing, :completed)
      assert ready.state == guide_state(:ready)
    end

    test "uses the current FSM state to select one duplicate scan route" do
      assert {:ok, idle} = GuideAgent.from_snapshot(snapshot(:welcome))
      assert {:ok, scanning, []} = GuideAgent.transition(idle, :scan_started)
      assert {:ok, retrying, []} = GuideAgent.transition(scanning, :scan_started)

      assert retrying.state.fsm.current == :scanning
      assert retrying.state.activity == :scanning

      assert {:ok, connection_setup, []} =
               GuideAgent.transition(retrying, :scan_succeeded, %{
                 phase: :connection_required
               })

      assert connection_setup.state.fsm.current == :connection_setup
      assert {:ok, rescanning, []} = GuideAgent.transition(connection_setup, :scan_started)
      assert rescanning.state.fsm.current == :scanning

      assert {:ok, model_verification} =
               GuideAgent.from_snapshot(snapshot(:provisioning, started_at: DateTime.utc_now()))

      assert {:ok, refreshing, []} =
               GuideAgent.transition(model_verification, :scan_started)

      assert refreshing.state.fsm.current == :scanning

      assert {:ok, owner_registration} =
               GuideAgent.from_snapshot(snapshot(:owner_required, started_at: DateTime.utc_now()))

      assert {:ok, refreshing_owner_models, []} =
               GuideAgent.transition(owner_registration, :scan_started)

      assert refreshing_owner_models.state.fsm.current == :scanning
    end

    test "keeps the current scene when recoverable work fails" do
      assert {:ok, idle} = GuideAgent.from_snapshot(snapshot(:welcome))
      assert {:ok, scanning, []} = GuideAgent.transition(idle, :scan_started)
      assert {:ok, scan_failed, []} = GuideAgent.transition(scanning, :scan_failed)

      assert scan_failed.state.fsm.current == :scanning
      assert scan_failed.state.activity == :idle
      assert scan_failed.state.error == :scan_failed

      assert {:ok, retrying, []} = GuideAgent.transition(scan_failed, :scan_started)
      assert retrying.state.error == nil
      assert retrying.state.activity == :scanning

      assert {:ok, verifying, []} =
               GuideAgent.transition(retrying, :scan_succeeded, %{phase: :provisioning})

      assert {:ok, finishing, []} = GuideAgent.transition(verifying, :finish_started)

      assert {:ok, failed, []} =
               GuideAgent.transition(finishing, :finish_failed, %{
                 error: :connection_timeout
               })

      assert failed.state.fsm.current == :model_verification
      assert failed.state.activity == :idle
      assert failed.state.error == :connection_timeout
    end

    test "moves model verification back to connection setup" do
      assert {:ok, verifying} =
               GuideAgent.from_snapshot(snapshot(:provisioning, started_at: DateTime.utc_now()))

      assert {:ok, connection_setup, []} =
               GuideAgent.transition(verifying, :connection_reset)

      assert connection_setup.state == guide_state(:connection_setup)
    end

    test "rejects an event that is not valid for the current scene" do
      assert {:ok, idle} = GuideAgent.from_snapshot(snapshot(:welcome))

      capture_log(fn ->
        assert {:error, error} = GuideAgent.transition(idle, :completed)
        assert error.details.code == :invalid_fsm_transition
      end)

      assert idle.state == guide_state(:idle)
    end

    test "rejects an unknown event before it reaches the Agent" do
      assert {:ok, idle} = GuideAgent.from_snapshot(snapshot(:welcome))
      assert {:error, :unknown_guide_event} = GuideAgent.transition(idle, :not_an_event)
      assert idle.state == guide_state(:idle)
    end
  end

  defp guide_state(scene) do
    %{fsm: %{definition_vsn: 1, current: scene}, activity: :idle, error: nil}
  end

  defp snapshot(phase, attrs \\ []) do
    struct!(
      Snapshot,
      Keyword.merge(
        [phase: phase, agent_name: "Jido", owner_registered?: false],
        attrs
      )
    )
  end
end
