defmodule JidokaLink.Signals.LocalRequest do
  @moduledoc false

  alias Jido.Joi

  use Jido.Signal,
    type: "jidoka.link.local.request",
    dataschema: "urn:jidoka:link:local:1",
    schema:
      Joi.object(
        %{
          "operation" => Joi.string() |> Joi.min(1) |> Joi.required(),
          "args" => Joi.list(Joi.any()) |> Joi.required()
        },
        unrecognized_keys: :error
      )
end
