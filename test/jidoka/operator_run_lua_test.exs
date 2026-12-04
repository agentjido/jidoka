defmodule Jidoka.OperatorRunLuaTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Agents.Operator.RunLua

  @dm %{agent_id: "operator", jidoka_operator_dm_id: "private-room"}

  test "each script starts with a fresh VM and the Link host function" do
    script = """
    assert(os == nil and io == nil and debug == nil and package == nil)
    assert(require == nil and load == nil and print == nil and jido == nil)
    assert(type(call) == "function" and current_room == "private-room")
    saved_value = "private"
    return saved_value
    """

    assert {:ok, %{"text" => "private"}} = RunLua.run(%{script: script}, @dm)

    assert {:ok, %{"text" => "nil"}} =
             RunLua.run(%{script: "return tostring(saved_value)"}, @dm)
  end

  test "returns a Lua table as JSON" do
    script = ~s(return {status = "ok", ids = {"operator", "helper"}})

    assert {:ok, %{"text" => text}} = RunLua.run(%{script: script}, @dm)
    assert Jason.decode!(text) == %{"status" => "ok", "ids" => ["operator", "helper"]}
  end

  test "returns Lua numbers as text and rejects unsupported output" do
    assert {:ok, %{"text" => "91"}} = RunLua.run(%{script: "return 13 * 7"}, @dm)
    assert {:ok, %{"text" => "2.5"}} = RunLua.run(%{script: "return 5 / 2"}, @dm)
    assert {:error, :invalid_lua_output} = RunLua.run(%{script: "return true"}, @dm)
  end

  test "requires Operator identity and bounds execution and output" do
    assert {:error, :operator_identity_required} =
             RunLua.run(%{script: ~s(return "hi")}, %{agent_id: "other"})

    assert {:ok, %{"text" => "nil"}} =
             RunLua.run(%{script: "return tostring(remember_note)"}, %{
               agent_id: "operator",
               jidoka_chat_room_id: "group-room"
             })

    assert {:error, :lua_execution_failed} =
             RunLua.run(%{script: "while true do end"}, @dm)

    assert {:error, :lua_execution_failed} =
             RunLua.run(%{script: ~s|return string.rep("x", 4097)|}, @dm)

    assert {:error, :invalid_lua_output} =
             RunLua.run(%{script: "local t = {}; t[1] = t; return t"}, @dm)

    assert {:error, :lua_output_too_large} =
             RunLua.run(
               %{
                 script:
                   ~s|local t = {}; for i = 1, 60 do t[i] = string.rep("x", 100) end; return t|
               },
               @dm
             )
  end
end
