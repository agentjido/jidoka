defmodule Jidoka.Data.Audit do
  @moduledoc """
  Produces redacted, read-only storage evidence for release qualification.

  The manifest contains counts and digests. It never contains Agent documents,
  database credentials, or checkpoint bytes.
  """

  require Ash.Query

  alias Jidoka.Agents.{Agent, AgentEvent, Domain, Projection, StoredAgent}

  @doc "Reads the selected database and returns a redacted evidence manifest."
  @spec run() :: {:ok, map()} | {:error, term()}
  def run do
    repo = Jidoka.Data.repo()

    with {:ok, agents} <- read_agents(),
         {:ok, events} <- read_events(),
         :ok <- event_continuity(events),
         {:ok, replayed} <- Projection.replay(events),
         {:ok, versions} <- migration_versions(repo),
         checkpoints <- repo.all(Jido.Persistence.Ecto.Record) do
      {:ok,
       %{
         artifact_version: to_string(Application.spec(:jidoka, :vsn)),
         compiled_target: Jidoka.Data.target(),
         migration_versions: versions,
         agent_count: length(agents),
         enabled_agent_count: Enum.count(agents, & &1.enabled),
         event_count: length(events),
         checkpoint_count: length(checkpoints),
         event_continuity: true,
         schema_fingerprint: digest(schema_value(versions)),
         agent_digest: digest(Enum.map(agents, &agent_value/1)),
         event_digest: digest(Enum.map(events, &event_value/1)),
         replay_digest: digest(Enum.map(replayed, &StoredAgent.comparable/1)),
         checkpoint_digest: digest(Enum.map(checkpoints, &checkpoint_value/1)),
         audited_at: DateTime.utc_now() |> DateTime.to_iso8601()
       }}
    end
  rescue
    _exception -> {:error, :audit_failed}
  end

  defp read_agents do
    Agent
    |> Ash.Query.sort(:id)
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp read_events do
    subject_type = AgentEvent.subject_type()

    AgentEvent
    |> Ash.Query.filter(subject_type == ^subject_type)
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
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

  defp agent_value(agent) do
    agent
    |> StoredAgent.from_record()
    |> StoredAgent.comparable()
  end

  defp event_value(event) do
    Map.take(event, [
      :id,
      :subject_type,
      :subject_id,
      :subject_version,
      :event_type,
      :event_version,
      :data,
      :metadata,
      :inserted_at
    ])
  end

  defp checkpoint_value(record) do
    %{key: record.key, value: record.value, write_token: record.write_token}
  end

  defp schema_value(versions) do
    %{
      migration_versions: versions,
      agents: resource_attributes(Agent),
      events: resource_attributes(AgentEvent),
      checkpoints: Jido.Persistence.Ecto.Record.__schema__(:fields)
    }
  end

  defp resource_attributes(resource) do
    resource
    |> Ash.Resource.Info.attributes()
    |> Enum.map(&{&1.name, &1.type, &1.allow_nil?})
    |> Enum.sort()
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
