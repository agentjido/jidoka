defmodule Jidoka.Repo.Migrations.CreateJidoPersistenceRecords do
  use Ecto.Migration

  def up, do: Jido.Persistence.Ecto.Migration.up(version: 1)
  def down, do: Jido.Persistence.Ecto.Migration.down(version: 1)
end
