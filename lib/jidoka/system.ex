defmodule Jidoka.System do
  use Boundary,
    deps: [Jidoka.{Release, Runtime}]

  @moduledoc """
  Builds the read-only System health view for application entry points.

  The view combines Runtime status with redacted storage audit evidence. It
  does not expose Agent documents, checkpoint bytes, or datastore records.
  """

  alias Jidoka.Release

  @doc "Returns Agent pool, storage, event stream, and projection health."
  @spec health() :: map()
  def health do
    health(Jidoka.Runtime.status([]), Release.audit_report())
  end

  @doc false
  @spec health(term(), term()) :: map()
  def health(runtime_status, storage_audit) do
    %{
      pool: pool_health(runtime_status),
      storage: storage_health(storage_audit)
    }
  end

  defp pool_health(%{"status" => status} = runtime) do
    %{
      status: status,
      ready: runtime["ready"],
      agents: runtime["agents"],
      running_agents: runtime["running_agents"]
    }
  end

  defp pool_health({:error, reason}), do: %{status: :unavailable, error: reason}
  defp pool_health(_other), do: %{status: :unavailable, error: :unknown_runtime_status}

  defp storage_health({:ok, audit}) do
    %{
      status: :healthy,
      target: audit.compiled_target,
      migration_count: length(audit.migration_versions),
      agent_count: audit.agent_count,
      enabled_agent_count: audit.enabled_agent_count,
      event_count: audit.event_count,
      checkpoint_count: audit.checkpoint_count,
      event_stream: %{status: :healthy, continuous: audit.event_continuity},
      projection: %{
        status: projection_status(audit),
        matches_replay: audit.agent_digest == audit.replay_digest
      },
      schema_fingerprint: audit.schema_fingerprint,
      checked_at: audit.audited_at
    }
  end

  defp storage_health({:error, :agent_projection_mismatch}) do
    %{
      status: :degraded,
      event_stream: %{status: :unknown, continuous: nil},
      projection: %{status: :unhealthy, matches_replay: false},
      error: :agent_projection_mismatch
    }
  end

  defp storage_health({:error, reason}) do
    %{
      status: :unavailable,
      event_stream: %{status: :unknown, continuous: nil},
      projection: %{status: :unknown, matches_replay: nil},
      error: reason
    }
  end

  defp projection_status(%{agent_digest: digest, replay_digest: digest}), do: :healthy
  defp projection_status(_audit), do: :unhealthy
end
