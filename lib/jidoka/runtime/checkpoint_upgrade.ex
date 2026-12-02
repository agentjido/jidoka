defmodule Jidoka.Runtime.CheckpointUpgrade do
  @moduledoc false

  # Jido rejects a saved Agent when the code of a module it references has
  # changed. This Action accepts the current code of the reasoning Flows that
  # Jidoka has reviewed. Any other changed module still blocks the Agent.
  use Jido.Action,
    name: "upgrade_checkpoint_references",
    description: "Accepts the current code of reviewed reasoning Flows for a saved Agent."

  alias Jidoka.Agents

  @impl Jido.Action
  def run(%{snapshot: %{agent: agent, references: references} = snapshot}, _context) do
    reviewed = Agents.reviewed_reasoning_flows()

    refreshed =
      Map.new(references, fn {module, digest} ->
        if module in reviewed and Code.ensure_loaded?(module),
          do: {module, module.module_info(:md5)},
          else: {module, digest}
      end)

    if refreshed == references do
      {:error, :no_reviewed_reference_changed}
    else
      # Jido requires a stored upgrade to advance the Agent version.
      {:ok,
       %{snapshot: %{snapshot | references: refreshed, agent: %{agent | vsn: agent.vsn + 1}}}}
    end
  end

  def run(_params, _context), do: {:error, :invalid_snapshot}
end
