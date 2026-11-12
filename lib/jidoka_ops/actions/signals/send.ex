defmodule JidokaOps.Actions.Signals.Send do
  @moduledoc "Sends one trusted Signal to another Agent's durable Ingress queue."

  use Jido.Action,
    id: "jidoka/ops/signals/send",
    vsn: 1,
    name: "send_signal",
    description: "Send one Signal to another Agent.",
    schema:
      Zoi.object(%{
        target_agent_id: Zoi.string() |> Zoi.min(1) |> Zoi.max(64),
        type: Zoi.string() |> Zoi.min(1) |> Zoi.max(255),
        data: Zoi.map() |> Zoi.default(%{}),
        subject: Zoi.string() |> Zoi.min(1) |> Zoi.max(255) |> Zoi.nullable() |> Zoi.default(nil)
      }),
    output_schema:
      Zoi.object(%{
        item_id: Zoi.string(),
        signal_id: Zoi.string(),
        status: Zoi.enum(["created", "duplicate"]),
        target_agent_id: Zoi.string()
      })

  alias JidokaOps.Principal

  @impl true
  def run(params, context) do
    with {:ok, principal} <- Principal.agent(context),
         do: JidokaOps.invoke(principal, "jidoka/ops/signals/send", params, :jido_action)
  end
end
