defmodule JidokaLink.Signals.ChatChanged do
  @moduledoc false

  alias Jido.Joi

  use Jido.Signal,
    type: "jidoka.link.event.chat.changed",
    dataschema: "urn:jidoka:link:chat.changed:1",
    default_source: "/jidoka/link",
    schema:
      Joi.object(
        %{
          "room_id" => Joi.string() |> Joi.required(),
          "subscription_id" => Joi.string() |> Joi.required()
        },
        unrecognized_keys: :error
      )
end
