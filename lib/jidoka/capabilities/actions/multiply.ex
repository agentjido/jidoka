defmodule Jidoka.Capabilities.Actions.Multiply do
  @moduledoc "Multiplies two numbers for an AI Agent tool call."

  use Jido.Action,
    id: "actions/multiply/v1",
    name: "multiply",
    description: "Multiply two numbers.",
    schema: Zoi.object(%{left: Zoi.number(), right: Zoi.number()}),
    output_schema: Zoi.object(%{value: Zoi.number()})

  @doc "Declares that this Action does not read or write Agent state."
  def workbench_testable?, do: true

  def state_requirements do
    %{"reads" => %{}, "writes" => %{}, "write_refinements" => %{}}
  end

  @impl true
  def run(%{left: left, right: right}, _context), do: {:ok, %{value: left * right}}
end
