defmodule JidokaLink.Operations.SubscriptionCommands do
  @moduledoc false

  alias Jido.Joi
  alias JidokaLink.{Operation, Subscriptions}

  @required_text Joi.string() |> Joi.min(1) |> Joi.max(128) |> Joi.required()

  @published [
    Operation.published(__ENV__, :subscribe,
      id: "subscriptions.subscribe",
      kind: "command",
      version: 1,
      description:
        "Subscribe to changes in a Chat room, to the outcome of a Chat turn, or to an Agent's submitted work.",
      target: "target",
      grant:
        {"event",
         %{
           "chat.changed" => "subscriptions.subscribe",
           "chat.turn.changed" => "chat.turn",
           "work.changed" => "work.get"
         }},
      events?: true,
      facade: {:subscribe_room, ["event", "target"]},
      schema:
        Joi.union([
          Joi.object(
            %{
              "event" => Joi.literal("chat.changed") |> Joi.required(),
              "target" => @required_text
            },
            unrecognized_keys: :error
          ),
          Joi.object(
            %{
              "event" => Joi.literal("chat.turn.changed") |> Joi.required(),
              "target" => @required_text,
              "room_id" => @required_text,
              "turn_id" => @required_text
            },
            unrecognized_keys: :error
          ),
          Joi.object(
            %{
              "event" => Joi.literal("work.changed") |> Joi.required(),
              "target" => Joi.string() |> Joi.min(1) |> Joi.max(255) |> Joi.required()
            },
            unrecognized_keys: :error
          )
        ])
    ),
    Operation.published(__ENV__, :unsubscribe,
      id: "subscriptions.unsubscribe",
      kind: "command",
      version: 1,
      description: "Remove a subscription from the current connection.",
      target: nil,
      events?: true,
      facade: {:unsubscribe, ["subscription_id"]},
      schema: Joi.object(%{"subscription_id" => @required_text}, unrecognized_keys: :error)
    )
  ]

  @doc "Returns the registered subscription operations."
  def operations, do: [published: @published]

  @doc "Applies a subscription command to the Link connection."
  def run(:subscribe, %{"event" => "chat.changed", "target" => room_id}, context) do
    subscribe(context, {:room, room_id})
  end

  def run(
        :subscribe,
        %{
          "event" => "chat.turn.changed",
          "target" => agent,
          "room_id" => room,
          "turn_id" => turn
        },
        context
      ) do
    subscribe(context, {:turn, room, agent, turn})
  end

  def run(:subscribe, %{"event" => "work.changed", "target" => agent}, context) do
    subscribe(context, {:work, agent})
  end

  def run(:unsubscribe, %{"subscription_id" => id}, context) do
    with :ok <- Subscriptions.unsubscribe(context, id) do
      {:ok, %{"subscription_id" => id}}
    end
  end

  defp subscribe(context, topic) do
    with {:ok, id} <- Subscriptions.subscribe(context, topic) do
      {:ok, %{"subscription_id" => id}}
    end
  end
end
