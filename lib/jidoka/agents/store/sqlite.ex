defmodule Jidoka.Agents.Store.Sqlite do
  @moduledoc false

  @doc false
  def lock_writer(_ids), do: :ok

  @doc false
  def lock_rebuild, do: :ok

  @doc false
  def read_lock_options, do: []

  @doc false
  def transaction_contract?(resources, repo) when is_list(resources) do
    repo.write_transactions?() and
      Enum.all?(resources, fn resource ->
        AshSqlite.DataLayer.Info.repo(resource) == repo and
          Ash.DataLayer.data_layer_can?(resource, :transact)
      end)
  end
end
