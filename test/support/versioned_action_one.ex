defmodule JidokaTest.Actions.VersionedOne do
  @moduledoc false

  use Jido.Action,
    name: "versioned_one",
    description: "Run version one of the versioned test Action.",
    schema: Zoi.object(%{value: Zoi.integer()}),
    output_schema: Zoi.object(%{value: Zoi.integer(), version: Zoi.literal(1)})

  def workbench_testable?, do: true

  def state_requirements do
    %{"reads" => %{}, "writes" => %{}, "write_refinements" => %{}}
  end

  @impl true
  def run(%{value: value}, _context), do: {:ok, %{value: value, version: 1}}
end
