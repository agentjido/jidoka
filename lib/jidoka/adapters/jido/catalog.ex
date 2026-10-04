defmodule Jidoka.Adapters.Jido.Catalog do
  @moduledoc """
  The trusted Jido code catalog for stored Agent documents.

  Documents can select entries from this catalog. They cannot create module
  names, atoms, schemas, or executable code from input strings.
  """

  @doc "Returns the state schema shared by the first data-defined Agents."
  @spec state_schema() :: Zoi.schema()
  def state_schema do
    Zoi.object(%{
      display_name: Zoi.string(),
      handled_count: Zoi.integer() |> Zoi.min(0) |> Zoi.default(0),
      last_message: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil),
      last_response: Zoi.string() |> Zoi.nullable() |> Zoi.default(nil)
    })
  end

  @doc "Returns the stable registry used to encode and decode Agent documents."
  @spec registry() :: Jido.Codec.Registry.t()
  def registry do
    Jido.Codec.Registry.new!(%{
      "agents/data" => {:agent, Jido.Agent},
      "actions/greet" => {:action, Jidoka.Actions.Greet},
      "schemas/conversational-agent" => {:schema, state_schema()}
    })
  end

  @doc "Decodes and validates one stored Agent document."
  @spec decode(map()) :: {:ok, Jido.Agent.definition()} | {:error, term()}
  def decode(document), do: Jido.Agent.Codec.decode(document, registry())
end
