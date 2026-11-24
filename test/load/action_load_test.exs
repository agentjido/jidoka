Code.require_file("support/load_case.ex", __DIR__)

defmodule JidokaTest.Load.ActionTest do
  use JidokaTest.Load.Case, async: false

  @tag :smoke
  test "saves and restores a short non-AI Session", do: run!(:action, 3)

  for turns <- [1_000, 5_000, 10_000] do
    @tag turns: turns
    test "saves and restores a non-AI Session after #{turns} Turns" do
      run!(:action, unquote(turns))
    end
  end
end
