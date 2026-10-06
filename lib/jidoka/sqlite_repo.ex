defmodule Jidoka.SqliteRepo do
  @moduledoc "The SQLite Repo used by the Desktop artifact."

  use AshSqlite.Repo, otp_app: :jidoka

  defoverridable migrations_path: 0

  @impl true
  def migrations_path, do: "priv/sqlite_repo/migrations"

  @impl true
  def write_transactions?, do: true
end
