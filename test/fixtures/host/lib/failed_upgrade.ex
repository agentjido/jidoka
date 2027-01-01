defmodule Pickle.FailedUpgrade do
  @moduledoc false

  use Ecto.Migration

  def up do
    Jidoka.Migrator.up(version: 19)
    execute(fn -> raise "host rejected the upgrade" end)
  end
end
