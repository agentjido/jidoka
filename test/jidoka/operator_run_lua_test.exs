defmodule Jidoka.OperatorRunLuaTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Agents.Operator.{Memory, Recall, Remember, RunLua}

  @dm %{agent_id: "operator", jidoka_operator_dm_id: "private-room"}

  test "direct and Lua writes share UTF-8 byte limits and never emit a denied directive" do
    for {key, text, valid} <- [
          {String.duplicate("a", 79), String.duplicate("b", 1999), true},
          {String.duplicate("é", 40), String.duplicate("é", 1000), true},
          {String.duplicate("a", 81), "test", false},
          {String.duplicate("é", 41), "test", false},
          {"test", String.duplicate("b", 2001), false}
        ] do
      script = ~s|local result, err = remember_note("#{key}", "#{text}"); return err or "saved"|
      direct = Remember.run(%{key: key, text: text}, @dm)
      lua = RunLua.run(%{script: script}, @dm)

      if valid do
        assert {:ok, _, [directive]} = direct
        assert {:ok, %{"text" => "saved"}, [^directive]} = lua
      else
        assert {:error, :invalid_input} = direct
        assert {:ok, %{"text" => "invalid_input"}} = lua
      end
    end

    assert {:error, :invalid_input} = Remember.run(%{key: <<255>>, text: "x"}, @dm)
    assert {:error, :invalid_input} = Remember.run(%{key: "x", text: <<255>>}, @dm)

    assert {:ok, %{"text" => "invalid_input"}} =
             RunLua.run(
               %{script: ~s|local _, err = remember_note("x", string.char(255)); return err|},
               @dm
             )
  end

  test "a restored multibyte key remains readable only in its original room" do
    key = String.duplicate("é", 41)
    stored = Memory.remember("private-room", key, "stored")
    context = Map.put(@dm, :agent_state, %{memory: %{notes: [stored]}})
    assert {:ok, %{found: true, text: "stored"}} = Recall.run(%{key: key}, context)

    assert {:ok, %{found: false}} =
             Recall.run(%{key: key}, %{context | jidoka_operator_dm_id: "other"})

    assert {:ok, %{"text" => "stored"}} =
             RunLua.run(%{script: ~s|return recall_note("#{key}").text|}, context)
  end

  test "the ninth Lua request has no effect and the collection keeps the 64 newest notes" do
    script =
      ~s|local err; for i=1,9 do local _,e = remember_note(tostring(i),"v"); err=e end; return err|

    assert {:ok, %{"text" => "call_limit"}, directives} = RunLua.run(%{script: script}, @dm)
    assert length(directives) == 8

    reduction = %Jido.Agent.Plugin.Reduction{
      plugin: Memory,
      agent_id: "operator",
      agent_module: Jido.Agent,
      signal: Jido.Signal.new!("test.notes", %{}, source: "/test"),
      state_before: %{},
      candidate_state: %{},
      prepared_input: %{},
      plugin_state: %{notes: []},
      directives: for(i <- 1..64, do: Memory.remember("private-room", to_string(i), "v"))
    }

    assert {:ok, memory} = Memory.reduce(reduction, [])
    assert length(memory.notes) == 64
    assert Memory.recall(memory.notes, "private-room", "1").found
    newest = Memory.remember("private-room", "65", "v")

    assert {:ok, updated} =
             Memory.reduce(%{reduction | plugin_state: memory, directives: [newest]}, [])

    assert length(updated.notes) == 64
    refute Memory.recall(updated.notes, "private-room", "1").found
    assert Memory.recall(updated.notes, "private-room", "65").found
  end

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
