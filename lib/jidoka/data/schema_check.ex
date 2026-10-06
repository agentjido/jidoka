defmodule Jidoka.Data.SchemaCheck do
  @moduledoc """
  Verifies that the selected database is ready for normal application startup.
  """

  alias Jidoka.Agents.Store

  @required_queries [
    "SELECT id, name, description, definition, initial_state, enabled, activation, version, inserted_at, updated_at FROM jidoka_agents WHERE 1 = 0",
    "SELECT id, subject_type, subject_id, subject_version, event_type, event_version, data, metadata, inserted_at FROM jidoka_agent_events WHERE 1 = 0",
    "SELECT key, value, write_token FROM jido_persistence_records WHERE 1 = 0"
  ]

  @doc "Checks migrations, required tables, and the selected transaction contract."
  @spec run(keyword()) :: :ok | {:error, term()}
  def run(opts \\ []) do
    repo = Jidoka.Data.repo()

    migrations =
      Keyword.get(opts, :migrations, fn ->
        Ecto.Migrator.migrations(repo, Jidoka.Data.Migrator.migration_path())
      end)

    query = Keyword.get(opts, :query, &Ecto.Adapters.SQL.query/3)

    with :ok <- Store.transaction_contract(),
         :ok <- check_migrations(migrations.()),
         :ok <- check_queries(repo, query),
         :ok <- check_integrity(repo, query) do
      :ok
    end
  rescue
    _exception -> {:error, {:schema_check_failed, :unavailable}}
  end

  defp check_migrations([]), do: {:error, {:schema_check_failed, :missing_migrations}}

  defp check_migrations(migrations) when is_list(migrations) do
    pending =
      for {status, version, _name} <- migrations, status != :up, do: version

    if pending == [],
      do: :ok,
      else: {:error, {:schema_check_failed, {:pending_migrations, Enum.sort(pending)}}}
  end

  defp check_migrations(_migrations), do: {:error, {:schema_check_failed, :migrations}}

  defp check_queries(repo, query) do
    Enum.reduce_while(@required_queries, :ok, fn statement, :ok ->
      case query.(repo, statement, []) do
        {:ok, _result} -> {:cont, :ok}
        {:error, _reason} -> {:halt, {:error, {:schema_check_failed, :required_tables}}}
      end
    end)
  end

  defp check_integrity(repo, query) do
    case Application.fetch_env!(:jidoka, :storage).target do
      :server ->
        :ok

      :desktop ->
        case query.(repo, "PRAGMA quick_check", []) do
          {:ok, %{rows: [["ok"]]}} -> :ok
          {:ok, _result} -> {:error, {:schema_check_failed, :integrity}}
          {:error, _reason} -> {:error, {:schema_check_failed, :integrity}}
        end
    end
  end
end
