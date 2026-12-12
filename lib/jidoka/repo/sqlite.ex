defmodule Jidoka.Repo.Sqlite do
  @moduledoc "The SQLite Repo used by the Desktop artifact."

  use AshSqlite.Repo, otp_app: :jidoka, adapter: Ecto.Adapters.Sediment

  defoverridable migrations_path: 0

  @impl true
  def migrations_path, do: "priv/repo/sqlite/migrations"

  @impl true
  def min_sqlite_version, do: %Version{major: 3, minor: 38, patch: 0}

  @impl true
  def write_transactions?, do: true

  # AshSqlite accepts this callback for custom Ecto adapters. A literal Repo
  # module fails its current verifier because Sediment is not in its adapter list.
  @doc false
  def ash_repo(_resource, _operation), do: __MODULE__
end
