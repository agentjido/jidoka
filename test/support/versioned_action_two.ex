defmodule JidokaTest.Actions.VersionedTwo do
  @moduledoc false

  use Jido.Action,
    name: "versioned_two",
    description: "Run version two of the versioned test Action.",
    schema: Zoi.object(%{delay_ms: Zoi.integer() |> Zoi.default(0), value: Zoi.integer()}),
    output_schema: Zoi.object(%{value: Zoi.integer(), version: Zoi.literal(2)})

  def workbench_testable?, do: true

  def state_requirements do
    %{"reads" => %{}, "writes" => %{}, "write_refinements" => %{}}
  end

  @impl true
  def run(%{delay_ms: delay_ms, value: value}, _context) do
    receive do
      :finish_versioned_action -> {:ok, %{value: value, version: 2}}
    after
      delay_ms -> {:ok, %{value: value, version: 2}}
    end
  end
end
