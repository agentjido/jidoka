defmodule Jidoka.System do
  @moduledoc """
  Builds the read-only System health view for application entry points.

  The view combines Runtime status with redacted storage audit evidence. It
  does not expose Actor documents, checkpoint bytes, or datastore records.
  """

  alias Jidoka.Release.Audit

  @doc "Returns topology, storage, event stream, and projection health."
  @spec health() :: map()
  def health do
    %{
      topology: topology_health(Jidoka.Runtime.status([])),
      storage: storage_health(Audit.run())
    }
  end

  defp topology_health(%{"status" => status} = runtime) do
    %{
      status: status,
      ready: runtime["ready"],
      activation: runtime["activation"],
      target_revision: runtime["target_revision"],
      active_members: runtime["active_members"],
      dormant_members: runtime["dormant_members"]
    }
  end

  defp topology_health({:error, reason}), do: %{status: :unavailable, error: reason}
  defp topology_health(_other), do: %{status: :unavailable, error: :unknown_runtime_status}

  defp storage_health({:ok, audit}) do
    %{
      status: :healthy,
      target: audit.compiled_target,
      migration_count: length(audit.migration_versions),
      actor_count: audit.actor_count,
      enabled_actor_count: audit.enabled_actor_count,
      event_count: audit.event_count,
      checkpoint_count: audit.checkpoint_count,
      event_stream: %{status: :healthy, continuous: audit.event_continuity},
      projection: %{
        status: projection_status(audit),
        matches_replay: audit.actor_digest == audit.replay_digest
      },
      schema_fingerprint: audit.schema_fingerprint,
      checked_at: audit.audited_at
    }
  end

  defp storage_health({:error, :actor_projection_mismatch}) do
    %{
      status: :degraded,
      event_stream: %{status: :unknown, continuous: nil},
      projection: %{status: :unhealthy, matches_replay: false},
      error: :actor_projection_mismatch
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

  defp projection_status(%{actor_digest: digest, replay_digest: digest}), do: :healthy
  defp projection_status(_audit), do: :unhealthy
end
