defmodule Jidoka.Onboarding.GuideAgentTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Jidoka.Onboarding.GuideAgent

  @connection %{
    source: :environment,
    provider: "openai",
    model: "openai:gpt-5-mini"
  }

  test "owns the active workflow and conversation state" do
    now = DateTime.utc_now()
    assert {:ok, idle} = GuideAgent.new(agent_name: "Ada")
    assert idle.state.fsm.current == :idle
    assert idle.state.conversation == []
    assert GuideAgent.snapshot(idle).phase == :welcome

    assert {:ok, scanning, []} =
             GuideAgent.transition(idle, :scan_started, %{
               agent_name: "Ada",
               started_at: now
             })

    assert scanning.state.fsm.current == :scanning
    assert scanning.state.activity == :scanning

    assert {:ok, owner_registration, []} =
             GuideAgent.transition(scanning, :scan_succeeded, %{
               owner_registered?: false,
               connection: nil,
               scan_completed_at: now
             })

    assert owner_registration.state.fsm.current == :owner_registration

    assert {:ok, selected, []} =
             GuideAgent.transition(owner_registration, :connection_selected, %{
               owner_registered?: false,
               connection: @connection,
               connection_confirmed_at: now
             })

    assert selected.state.fsm.current == :owner_registration
    assert selected.state.connection == @connection

    assert {:ok, verifying, []} =
             GuideAgent.transition(selected, :owner_registered, %{
               owner_registered?: true,
               owner_name: "Ada Owner",
               owner_email: "ada@example.test",
               connection: @connection
             })

    assert verifying.state.fsm.current == :model_verification

    assert {:ok, finishing, []} = GuideAgent.transition(verifying, :finish_started)
    assert finishing.state.activity == :finishing

    assert {:ok, verified, []} =
             GuideAgent.transition(finishing, :connection_verified, %{
               connection_verified_at: now
             })

    assert {:ok, ready, []} = GuideAgent.transition(verified, :handoff_completed)
    assert ready.state.fsm.current == :ready

    assert {:ok, complete, []} =
             GuideAgent.transition(ready, :completed, %{completed_at: now})

    snapshot = GuideAgent.snapshot(complete)
    assert snapshot.phase == :complete
    assert snapshot.owner_registered?
    assert snapshot.connection == @connection

    assert Enum.map(complete.state.conversation, & &1["event"]) == [
             "scan_started",
             "scan_succeeded",
             "connection_selected",
             "owner_registered",
             "finish_started",
             "connection_verified",
             "handoff_completed",
             "completed"
           ]
  end

  test "selects the next scene from owner and connection facts" do
    now = DateTime.utc_now()
    assert {:ok, idle} = GuideAgent.new()

    assert {:ok, scanning, []} =
             GuideAgent.transition(idle, :scan_started, %{agent_name: "Jido", started_at: now})

    assert {:ok, connection_setup, []} =
             GuideAgent.transition(scanning, :scan_succeeded, %{
               owner_registered?: true,
               connection: nil
             })

    assert connection_setup.state.fsm.current == :connection_setup
    assert {:ok, rescanning, []} = GuideAgent.transition(connection_setup, :scan_started)

    assert {:ok, model_verification, []} =
             GuideAgent.transition(rescanning, :scan_succeeded, %{
               owner_registered?: true,
               connection: @connection
             })

    assert model_verification.state.fsm.current == :model_verification
  end

  test "keeps recoverable errors in the current scene" do
    assert {:ok, idle} = GuideAgent.new()
    assert {:ok, scanning, []} = GuideAgent.transition(idle, :scan_started)
    assert {:ok, failed_scan, []} = GuideAgent.transition(scanning, :scan_failed)
    assert failed_scan.state.fsm.current == :scanning
    assert failed_scan.state.error == :scan_failed

    assert {:ok, retrying, []} = GuideAgent.transition(failed_scan, :scan_started)

    assert {:ok, verifying, []} =
             GuideAgent.transition(retrying, :scan_succeeded, %{
               owner_registered?: true,
               connection: @connection
             })

    assert {:ok, finishing, []} = GuideAgent.transition(verifying, :finish_started)

    assert {:ok, failed_finish, []} =
             GuideAgent.transition(finishing, :finish_failed, %{
               error: :connection_timeout
             })

    assert failed_finish.state.fsm.current == :model_verification
    assert failed_finish.state.activity == :idle
    assert failed_finish.state.error == :connection_timeout
  end

  test "rejects invalid and unknown events" do
    assert {:ok, idle} = GuideAgent.new()

    capture_log(fn ->
      assert {:error, _error} = GuideAgent.transition(idle, :completed)
    end)

    assert {:error, :unknown_guide_event} = GuideAgent.transition(idle, :unknown)
    assert idle.state.fsm.current == :idle
  end

  test "does not let a retry change the Agent name" do
    now = DateTime.utc_now()
    assert {:ok, idle} = GuideAgent.new(agent_name: "Ada")

    assert {:ok, scanning, []} =
             GuideAgent.transition(idle, :scan_started, %{
               agent_name: "Ada",
               started_at: now
             })

    assert {:error, :invalid_transition} =
             GuideAgent.transition(scanning, :scan_started, %{
               agent_name: "Different",
               started_at: now
             })
  end
end
