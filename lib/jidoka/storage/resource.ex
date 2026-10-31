defmodule Jidoka.Storage.Resource do
  @moduledoc """
  Defines a durable Ash resource for the compiled Jidoka storage target.
  """

  @storage Application.compile_env!(:jidoka, :storage)

  defmacro __using__(opts) do
    extensions =
      [AshPostgres.DataLayer, AshSqlite.DataLayer]
      |> Kernel.++(Keyword.get(opts, :extensions, []))
      |> Enum.uniq()

    opts =
      opts
      |> Keyword.put(:data_layer, @storage.data_layer)
      |> Keyword.put(:extensions, extensions)

    quote do
      use Ash.Resource, unquote(opts)
    end
  end
end
