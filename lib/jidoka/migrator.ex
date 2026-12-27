defmodule Jidoka.Migrator do
  use Boundary, deps: [Jidoka.Storage]

  @moduledoc """
  Applies versioned PostgreSQL migrations for Jidoka.

  Pin a version in each host migration. For example:

      def up, do: Jidoka.Migrator.up(version: 19)
      def down, do: Jidoka.Migrator.down(version: 1)

  Configure `config :jidoka, repo: MyApp.Repo` to use the host AshPostgres
  Repo. Run these calls inside an Ecto migration on that Repo. The host
  transaction covers both the DDL and Jidoka's version records.

  With the dedicated Jidoka Repo, migration runs independently and retains
  its existing Ecto history. A retry skips completed versions.
  """

  alias Ecto.Adapters.SQL
  alias Jidoka.Migrator.Host
  alias Jidoka.Storage

  # Keep these IDs in order. Each position is a public migration version.
  @versions [
    20_261_031_143_250,
    20_261_123_200_000,
    20_261_124_014_752,
    20_261_124_135_458,
    20_261_124_140_815,
    20_261_124_141_307,
    20_261_124_141_309,
    20_261_124_211_630,
    20_261_124_212_355,
    20_261_125_154_625,
    20_261_128_180_000,
    20_261_129_022_500,
    20_261_129_204_253,
    20_261_129_205_530,
    20_261_207_132_716,
    20_261_207_144_451,
    20_261_213_005_757,
    20_261_213_022_809,
    20_261_223_224_014
  ]

  @doc false
  def versions, do: @versions

  @doc "Returns the latest migration version in this package."
  @spec current_version() :: pos_integer()
  def current_version, do: length(@versions)

  @doc "Returns the highest applied version, or zero for a new database."
  @spec migrated_version() :: non_neg_integer()
  def migrated_version do
    require_postgres!()

    with_repo(fn repo ->
      applied =
        if Storage.shared_repo?(repo),
          do: Host.applied(repo),
          else: Ecto.Migrator.migrated_versions(repo)

      applied = MapSet.new(applied)

      @versions
      |> Enum.with_index(1)
      |> Enum.filter(fn {id, _version} -> MapSet.member?(applied, id) end)
      |> List.last({nil, 0})
      |> elem(1)
    end)
  end

  @doc "Applies migrations through the specified version, inclusive. Defaults to the latest."
  @spec up(keyword()) :: :ok
  def up(opts \\ []) do
    version = migration_version!(opts, current_version())

    migrate(:up, version)
  end

  @doc """
  Reverts migrations through the specified version, inclusive.

  For example, `down(version: 9)` reverts version 9 and leaves version 8.
  The default reverts all Jidoka migrations. A rollback can remove data.
  """
  @spec down(keyword()) :: :ok
  def down(opts \\ []) do
    version = migration_version!(opts, 1)

    migrate(:down, version)
  end

  defp migrate(direction, version) do
    require_postgres!()
    repo = Storage.repo()

    if Storage.shared_repo?(repo) do
      Host.run(repo, direction, version)
    else
      with_repo(&run_dedicated(&1, direction, version))
    end
  end

  defp run_dedicated(repo, direction, version) do
    if direction == :up and legacy_postgres_schema?(repo) do
      raise Ecto.MigrationError, "the legacy Jidoka schema requires a separate database"
    end

    migrate_postgres(repo, Storage.migration_path(), direction, version)
    :ok
  end

  @doc false
  def migrate_postgres(repo, path, direction, version) do
    id = Enum.fetch!(@versions, version - 1)
    Ecto.Migrator.run(repo, path, direction, to: id)
  end

  @doc false
  def legacy_postgres_schema?(repo) do
    result = SQL.query!(repo, "SELECT to_regclass('jidoka_agents') IS NOT NULL", [])
    match?(%{rows: [[true]]}, result)
  end

  defp migration_version!(opts, default) do
    opts = Keyword.validate!(opts, version: default)
    version = Keyword.fetch!(opts, :version)

    if is_integer(version) and version >= 1 and version <= current_version() do
      version
    else
      raise ArgumentError, "Jidoka migration version must be between 1 and #{current_version()}"
    end
  end

  defp require_postgres! do
    if Storage.target() != :server do
      raise Ecto.MigrationError, "versioned Jidoka migrations require the PostgreSQL target"
    end
  end

  defp with_repo(operation) do
    case Application.load(:jidoka) do
      :ok -> :ok
      {:error, {:already_loaded, :jidoka}} -> :ok
      {:error, _reason} -> raise Ecto.MigrationError, "could not load the Jidoka application"
    end

    case Ecto.Migrator.with_repo(Jidoka.Storage.repo(), operation) do
      {:ok, result, _apps} -> result
      {:error, _reason} -> raise Ecto.MigrationError, "could not start the Jidoka repository"
    end
  end
end
