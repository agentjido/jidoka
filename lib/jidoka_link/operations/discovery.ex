defmodule JidokaLink.Operations.Discovery do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.{Catalog, Operation}

  @search Operation.published(__ENV__, :search,
            id: "catalog.search",
            kind: "query",
            version: 1,
            description: "Find operations available to the caller.",
            target: nil,
            facade: {:search, ["text"]},
            schema:
              Joi.object(
                %{
                  "detail" => Joi.enum(["summary", "full"]) |> Joi.optional(),
                  "kind" => Joi.enum(["command", "query"]) |> Joi.optional(),
                  "text" => Joi.string() |> Joi.max(200) |> Joi.optional()
                },
                unrecognized_keys: :error
              )
          )

  @doc "Returns the registered discovery operations."
  def operations, do: [published: [@search]]

  @doc "Dispatches an operation discovery query."
  def run(:search, input, context), do: Catalog.search(input, context)
end
