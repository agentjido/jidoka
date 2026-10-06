defmodule Jidoka.Data.Resource do
  @moduledoc false
  @storage Application.compile_env!(:jidoka, :storage)

  defmacro __using__(opts) do
    quote do
      use Ash.Resource,
          unquote(
            Keyword.merge(opts,
              data_layer: @storage.data_layer,
              extensions: [AshPostgres.DataLayer, AshSqlite.DataLayer]
            )
          )
    end
  end
end
