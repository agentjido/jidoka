defmodule Jidoka.Storage.Resource do
  @moduledoc """
  Defines a durable Ash resource for the compiled Jidoka storage target.
  """

  alias Jidoka.Repo.Postgres
  alias Jidoka.Storage.Database

  defmacro __using__(opts) do
    extensions =
      [AshPostgres.DataLayer, AshSqlite.DataLayer]
      |> Kernel.++(Keyword.get(opts, :extensions, []))
      |> Enum.uniq()

    opts =
      opts
      |> Keyword.put(:data_layer, Database.data_layer())
      |> Keyword.put(:extensions, extensions)

    quote do
      use Ash.Resource, unquote(opts)

      postgres do
        repo &Postgres.ash_repo/2
      end
    end
  end
end
