defmodule JidokaLink.Signals.WorkChanged do
  @moduledoc false

  alias Jido.Joi

  use Jido.Signal,
    type: "jidoka.link.event.work.changed",
    dataschema: "urn:jidoka:link:work.changed:1",
    default_source: "/jidoka/link",
    schema:
      Joi.object(
        %{
          "agent_id" => Joi.string() |> Joi.required(),
          "id" => Joi.string() |> Joi.required(),
          "subscription_id" => Joi.string() |> Joi.required()
        },
        unrecognized_keys: :error
      )
end
