defmodule JidokaTest.Actions.InvalidWorkbenchDeclaration do
  @moduledoc false

  use Jido.Action,
    name: "invalid_workbench_declaration",
    description: "Declare workbench testing without a state contract.",
    schema: Zoi.object(%{})

  def workbench_testable?, do: true

  @impl true
  def run(_params, _context), do: {:ok, %{}}
end
