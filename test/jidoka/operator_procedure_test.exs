defmodule Jidoka.OperatorProcedureTest do
  # The real Lua worker has a two-second limit, including module loading.
  # Keep the proof independent of concurrent coverage and compilation work.
  use ExUnit.Case, async: false

  alias JidokaTest.OperatorArithmeticProcedure, as: Procedure

  @input %{left: 13, right: 7, offset: 4}
  @context %{agent_id: "operator", jidoka_chat_room_id: "offline-room"}

  test "proves both Lua results before accepting the answer" do
    assert {:ok, %{multiplication: product, addition: total}} =
             Jido.Exec.run(Procedure, @input, @context)

    assert product.value == 91
    assert total.value == 95
    assert Procedure.grade([product, total], "95") == :pass
    assert Procedure.grade([product], "95") == :fail
    assert Procedure.grade([product, total], "96") == :fail
  end

  test "does not run addition after a missing, wrong, or invalid product" do
    for {result, reason} <- [
          {{:error, :lua_execution_failed}, :lua_execution_failed},
          {{:error, :lua_timeout}, :lua_timeout},
          {{:ok, %{"text" => "90"}}, :unverified_arithmetic_step},
          {{:ok, %{"text" => "91.0"}}, :unverified_arithmetic_step}
        ] do
      test = self()

      run = fn %{script: script}, _context ->
        send(test, {:lua_script, script})
        result
      end

      assert {:error, %{details: %{reason: ^reason}}} =
               Jido.Exec.run(Procedure, @input, Map.put(@context, :lua_runner, run))

      assert_received {:lua_script, "return 13 * 7"}
      refute_received {:lua_script, _other}
    end
  end
end
