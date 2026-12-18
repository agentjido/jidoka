Code.require_file("support/load_case.ex", __DIR__)

defmodule JidokaTest.Load.ReActTest do
  use JidokaTest.Load.Case, async: false

  alias JidokaTest.Load.Case, as: LoadCase

  @tag :smoke
  test "runs a Runic tool loop and restores a short ReAct Session", do: run!(:react, 3)

  for inactive <- [0, 100] do
    @tag :next_turn
    test "measures one more ReAct Turn with #{inactive} inactive Sessions" do
      LoadCase.next_turn!(unquote(inactive))
    end
  end

  for turns <- [16, 1_000, 5_000, 10_000] do
    @tag turns: turns
    test "runs a Runic tool loop for each of #{turns} ReAct Turns" do
      run!(:react, unquote(turns))
    end
  end
end
