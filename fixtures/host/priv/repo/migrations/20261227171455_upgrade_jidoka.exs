defmodule Pickle.Repo.Migrations.UpgradeJidoka do
  use Ecto.Migration

  def up, do: Jidoka.Migrator.up(version: 19)
  def down, do: Jidoka.Migrator.down(version: 19)
end
