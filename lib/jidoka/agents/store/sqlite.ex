defmodule Jidoka.Agents.Store.Sqlite do
  @moduledoc false

  @doc false
  def lock_writer(_ids), do: :ok

  @doc false
  def lock_rebuild, do: :ok

  @doc false
  def read_lock_options, do: []

  @doc false
  def transaction_contract?(agent, event, repo) do
    AshSqlite.DataLayer.Info.repo(agent) == repo and
      AshSqlite.DataLayer.Info.repo(event) == repo and
      repo.write_transactions?() and
      Ash.DataLayer.data_layer_can?(agent, :transact) and
      Ash.DataLayer.data_layer_can?(event, :transact)
  end
end
