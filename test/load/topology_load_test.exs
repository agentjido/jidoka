Code.require_file("support/load_case.ex", __DIR__)

defmodule JidokaTest.Load.TopologyTest do
  use JidokaTest.Load.Case, async: false

  @tag :smoke
  test "restores a root and three durable members after three rounds", do: run!(:topology, 3)

  for turns <- [1_000, 5_000, 10_000] do
    @tag turns: turns
    test "restores a root and three durable members after #{turns} Turns per Agent" do
      run!(:topology, unquote(turns))
    end
  end
end
