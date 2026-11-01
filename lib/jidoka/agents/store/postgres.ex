defmodule Jidoka.Agents.Store.Postgres do
  @moduledoc false

  @maintenance_lock 5_363_821_650_755_649
  @agent_lock_namespace "jidoka-agent"

  @doc false
  def lock_writer(ids) do
    query!("SELECT pg_advisory_xact_lock_shared($1)", [@maintenance_lock])

    ids
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.each(fn id ->
      query!(
        "SELECT pg_advisory_xact_lock(hashtext($1), hashtext($2))",
        [@agent_lock_namespace, id]
      )
    end)

    :ok
  end

  @doc false
  def lock_rebuild do
    query!("SELECT pg_advisory_xact_lock($1)", [@maintenance_lock])
    :ok
  end

  @doc false
  def read_lock_options, do: [lock: "FOR UPDATE"]

  @doc false
  def transaction_contract?(resources, repo) when is_list(resources) do
    Enum.all?(resources, fn resource ->
      AshPostgres.DataLayer.Info.repo(resource, :mutate) == repo and
        Ash.DataLayer.data_layer_can?(resource, :transact)
    end)
  end

  defp query!(statement, params),
    do: Ecto.Adapters.SQL.query!(Jidoka.Repo.Postgres, statement, params)
end
