defmodule Jidoka.Repo.Sqlite do
  @moduledoc "The SQLite Repo used by the Desktop artifact."

  alias Ecto.Migration.Runner, as: MigrationRunner

  use AshSqlite.Repo, otp_app: :jidoka, adapter: Ecto.Adapters.Sediment

  defoverridable migrations_path: 0

  @impl true
  def migrations_path, do: "priv/repo/sqlite/migrations"

  @impl true
  def min_sqlite_version, do: %Version{major: 3, minor: 38, patch: 0}

  @impl true
  def write_transactions?, do: true

  # Sediment 0.2.0-beta.2 matches QueryExpr for ON clauses. Ecto 3.15
  # builds BooleanExpr instead. Only adapt simple, explicit joins.
  @impl true
  def prepare_query(operation, query, opts) do
    {query, opts} = super(operation, query, opts)
    {sediment_query(query), opts}
  end

  defp sediment_query(query) do
    %{
      query
      | joins: Enum.map(query.joins, &sediment_join/1),
        wheres: Enum.map(query.wheres, &sediment_filter/1)
    }
  end

  # Ash checks shared room membership with a join inside EXISTS.
  defp sediment_filter(%{subqueries: [_ | _] = queries} = filter) do
    %{filter | subqueries: Enum.map(queries, &sediment_subquery/1)}
  end

  defp sediment_filter(filter), do: filter

  defp sediment_subquery(%Ecto.SubQuery{query: query} = subquery) do
    %{subquery | query: sediment_query(query)}
  end

  defp sediment_join(%{assoc: nil, on: %Ecto.Query.BooleanExpr{subqueries: []} = on} = join) do
    # Ash can supply a query as the join source. Keep its filters inside a
    # subquery so Ecto does not merge them into an already converted ON.
    source =
      case join.source do
        %Ecto.Query{} = query -> Ecto.Query.subquery(sediment_query(query))
        %Ecto.SubQuery{} = subquery -> sediment_subquery(subquery)
        source -> source
      end

    condition = %Ecto.Query.QueryExpr{
      expr: on.expr,
      params: on.params,
      file: on.file,
      line: on.line
    }

    %{join | source: source, on: condition}
  end

  defp sediment_join(join), do: join

  @doc "Adds a SQLite column with a named CHECK constraint in a Sediment migration."
  @spec add_checked(atom(), atom(), keyword()) :: :ok
  def add_checked(column, type, opts)
      when is_atom(column) and type in [:integer, :bigint, :varchar] do
    # Ecto SQL 3.15 rejects Sediment's :check option in add/3. Send the
    # same column command to the migration runner so the DDL stays intact.
    opts = Keyword.validate!(opts, [:check, :default, :null, :primary_key, :size])
    %{name: _, expr: _} = Keyword.fetch!(opts, :check)
    MigrationRunner.subcommand({:add, column, type, opts})
  end

  # AshSqlite accepts this callback for custom Ecto adapters. A literal Repo
  # module fails its current verifier because Sediment is not in its adapter list.
  @doc false
  def ash_repo(_resource, _operation), do: __MODULE__
end
