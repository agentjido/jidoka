defmodule JidokaOps.Actions.Signals.Claim do
  @moduledoc "Claims one Signal from the current Agent's durable Ingress queue."

  use Jido.Action,
    id: "jidoka/ops/signals/claim",
    vsn: 1,
    name: "claim_signal",
    description: "Claim the next available Signal for the current Agent.",
    schema: Zoi.object(%{}),
    output_schema:
      Zoi.object(%{
        claim_id: Zoi.string() |> Zoi.nullable(),
        claimed_until: Zoi.string() |> Zoi.nullable(),
        item_id: Zoi.string() |> Zoi.nullable(),
        signal: Zoi.map() |> Zoi.nullable(),
        status: Zoi.enum(["claimed", "empty", "busy"])
      })

  alias JidokaOps.Principal

  @impl true
  def run(params, context) do
    with {:ok, principal} <- Principal.agent(context),
         do: JidokaOps.invoke(principal, "jidoka/ops/signals/claim", params, :jido_action)
  end
end
