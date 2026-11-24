defmodule Jidoka.Release.Audit do
  @moduledoc """
  Produces redacted, read-only storage evidence for release qualification.

  The manifest contains counts and digests. It never contains Agent documents,
  database credentials, or checkpoint bytes.
  """

  alias Jidoka.Agents
  alias Jidoka.Release.Schema

  @doc "Reads the selected database and returns a redacted evidence manifest."
  @spec run() :: {:ok, map()} | {:error, term()}
  def run do
    repo = Jidoka.Storage.repo()

    with {:ok, definitions} <- Agents.list(),
         {:ok, revision_count} <- revision_count(repo),
         {:ok, versions} <- migration_versions(repo),
         {:ok, catalog} <-
           Schema.catalog(repo, &Ecto.Adapters.SQL.query/3, Jidoka.Storage.target()),
         :ok <- Schema.validate(catalog, Jidoka.Storage.target(), :current),
         {:ok, checkpoints} <- Jidoka.Storage.checkpoint_records() do
      {:ok,
       %{
         artifact_version: to_string(Application.spec(:jidoka, :vsn)),
         compiled_target: Jidoka.Storage.target(),
         migration_versions: versions,
         agent_count: length(definitions),
         revision_count: revision_count,
         checkpoint_count: length(checkpoints),
         schema_fingerprint: digest(%{migration_versions: versions, live_catalog: catalog}),
         agent_digest: digest(Enum.map(definitions, & &1.document)),
         checkpoint_digest: digest(Enum.map(checkpoints, &checkpoint_value/1)),
         audited_at: DateTime.utc_now() |> DateTime.to_iso8601()
       }}
    end
  rescue
    _exception -> {:error, :audit_failed}
  end

  defp revision_count(repo) do
    case Ecto.Adapters.SQL.query(
           repo,
           "SELECT count(*) FROM jidoka_agent_revision",
           []
         ) do
      {:ok, %{rows: [[count]]}} -> {:ok, count}
      {:error, _} -> {:error, :audit_failed}
    end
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
