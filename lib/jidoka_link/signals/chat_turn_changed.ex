defmodule JidokaLink.Signals.ChatTurnChanged do
  @moduledoc false

  alias Jido.Joi

  use Jido.Signal,
    type: "jidoka.link.event.chat.turn.changed",
    dataschema: "urn:jidoka:link:chat.turn.changed:1",
    default_source: "/jidoka/link",
    schema:
      Joi.object(
        %{
          "room_id" => Joi.string() |> Joi.required(),
          "agent_id" => Joi.string() |> Joi.required(),
          "turn_id" => Joi.string() |> Joi.required(),
          "subscription_id" => Joi.string() |> Joi.required()
        },
        unrecognized_keys: :error
      )
end
