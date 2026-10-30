defmodule Jidoka.Release.Audit do
  @moduledoc """
  Produces redacted, read-only storage evidence for release qualification.

  The manifest contains counts and digests. It never contains Agent documents,
  database credentials, or checkpoint bytes.
  """

  alias Jidoka.Agents.{Store, StoredAgent}
  alias Jidoka.Release.Schema

  @doc "Reads the selected database and returns a redacted evidence manifest."
  @spec run() :: {:ok, map()} | {:error, term()}
  def run do
    repo = Jidoka.Storage.Database.repo()

    with {:ok, snapshot} <- Store.audit_snapshot(),
         :ok <- event_continuity(snapshot.events),
         {:ok, versions} <- migration_versions(repo),
         {:ok, catalog} <-
           Schema.catalog(repo, &Ecto.Adapters.SQL.query/3, Jidoka.Storage.Profile.target()),
         :ok <- Schema.validate(catalog, Jidoka.Storage.Profile.target(), :current),
         {:ok, checkpoints} <- Jidoka.Storage.Checkpoints.records() do
      {:ok,
       %{
         artifact_version: to_string(Application.spec(:jidoka, :vsn)),
         compiled_target: Jidoka.Storage.Profile.target(),
         migration_versions: versions,
         agent_count: length(snapshot.agents),
         enabled_agent_count: Enum.count(snapshot.agents, & &1.enabled),
         event_count: length(snapshot.events),
         checkpoint_count: length(checkpoints),
         event_continuity: true,
         schema_fingerprint: digest(schema_value(versions, snapshot.schema, catalog)),
         agent_digest: digest(Enum.map(snapshot.agents, &StoredAgent.canonical/1)),
         event_digest: digest(snapshot.events),
         replay_digest: digest(Enum.map(snapshot.replayed, &StoredAgent.canonical/1)),
         checkpoint_digest: digest(Enum.map(checkpoints, &checkpoint_value/1)),
         audited_at: DateTime.utc_now() |> DateTime.to_iso8601()
       }}
    end
  rescue
    _exception -> {:error, :audit_failed}
  end

  defp event_continuity(events) do
    gaps =
      events
      |> Enum.group_by(& &1.subject_id)
      |> Enum.flat_map(fn {id, subject_events} ->
        actual = Enum.map(subject_events, & &1.subject_version)
        expected = Enum.to_list(1..length(actual))
        if actual == expected, do: [], else: [{id, actual}]
      end)

    if gaps == [], do: :ok, else: {:error, {:event_gaps, Enum.map(gaps, &elem(&1, 0))}}
  end

  defp migration_versions(repo) do
    case Ecto.Adapters.SQL.query(
           repo,
           "SELECT version FROM schema_migrations ORDER BY version",
           []
         ) do
      {:ok, %{rows: rows}} -> {:ok, Enum.map(rows, &hd/1)}
      {:error, _reason} -> {:error, :migration_ledger_unavailable}
    end
  end

  defp checkpoint_value(record) do
    %{key: record.key, value: record.value, write_token: record.write_token}
  end

  defp schema_value(versions, resource_schema, catalog) do
    %{
      migration_versions: versions,
      agents: resource_schema.agents,
      events: resource_schema.events,
      checkpoints: [:key, :value, :write_token],
      live_catalog: catalog
    }
  end

  defp digest(value) do
    value
    |> canonical()
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp canonical(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp canonical(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value)

  defp canonical(value) when is_map(value) do
    value
    |> Enum.map(fn {key, item} -> {canonical(key), canonical(item)} end)
    |> Enum.sort()
  end

  defp canonical(value) when is_list(value), do: Enum.map(value, &canonical/1)
  defp canonical(value) when is_tuple(value), do: value |> Tuple.to_list() |> canonical()
  defp canonical(value), do: value
end
