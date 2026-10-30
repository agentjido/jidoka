defmodule Jidoka.SystemTest do
  use ExUnit.Case, async: true

  alias Jidoka.System

  test "projects unavailable Runtime and storage results without internal data" do
    assert %{
             pool: %{status: :unavailable, error: :pool_down},
             storage: %{
               status: :degraded,
               event_stream: %{status: :unknown, continuous: nil},
               projection: %{status: :unhealthy, matches_replay: false},
               error: :agent_projection_mismatch
             }
           } = System.health({:error, :pool_down}, {:error, :agent_projection_mismatch})

    assert %{
             pool: %{status: :unavailable, error: :unknown_runtime_status},
             storage: %{
               status: :unavailable,
               event_stream: %{status: :unknown, continuous: nil},
               projection: %{status: :unknown, matches_replay: nil},
               error: :storage_down
             }
           } = System.health(:invalid_runtime_status, {:error, :storage_down})
  end

  test "marks a mismatched successful projection as unhealthy" do
    audit = %{
      compiled_target: :desktop,
      migration_versions: [1, 2],
      agent_count: 2,
      enabled_agent_count: 1,
      event_count: 4,
      checkpoint_count: 1,
      event_continuity: true,
      agent_digest: "stored",
      replay_digest: "replayed",
      schema_fingerprint: "schema",
      audited_at: ~U[2026-10-29 00:00:00Z]
    }

    assert %{
             pool: %{status: "ready", ready: true, agents: 2, running_agents: 1},
             storage: %{
               status: :healthy,
               migration_count: 2,
               projection: %{status: :unhealthy, matches_replay: false}
             }
           } =
             System.health(
               %{
                 "status" => "ready",
                 "ready" => true,
                 "agents" => 2,
                 "running_agents" => 1
               },
               {:ok, audit}
             )
  end
end
