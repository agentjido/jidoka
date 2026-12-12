defmodule JidokaLink.Operation do
  @moduledoc """
  Declares published Link operations.

  A host implements `operations/0` and `run/3`. It builds each operation
  with `published/3` at compile time and registers its module in Jidoka's
  `:link_operation_modules` runtime configuration.
  """

  @callback operations() :: [published: [map()]]
  @callback run(atom(), map(), JidokaLink.context()) ::
              {:ok, term()} | {:error, atom() | %{required(String.t()) => term()}}

  # Jido's catalog accepts one definition module per Signal type and schema.
  # Compile those modules from the declarations in each feature file.

  @doc "Registers an operation and compiles its versioned Signal module."
  def published(%Macro.Env{module: group} = env, handler, opts) do
    id = Keyword.fetch!(opts, :id)
    kind = Keyword.fetch!(opts, :kind)
    version = Keyword.fetch!(opts, :version)

    signal = Module.concat(group, Macro.camelize(Atom.to_string(handler)) <> "V#{version}")

    definition = [
      type: "jidoka.link.#{kind}.#{id}",
      dataschema: "urn:jidoka:link:#{id}:#{version}",
      schema: Keyword.fetch!(opts, :schema)
    ]

    Module.create(
      signal,
      quote do
        @moduledoc false
        use Jido.Signal, unquote(Macro.escape(definition))
      end,
      Macro.Env.location(env)
    )

    %{
      id: id,
      kind: kind,
      version: version,
      signal: signal,
      group: group,
      handler: handler,
      description: Keyword.fetch!(opts, :description),
      target: Keyword.fetch!(opts, :target),
      grant: Keyword.get(opts, :grant, id),
      events?: Keyword.get(opts, :events?, false),
      facade: Keyword.get(opts, :facade)
    }
  end
end
