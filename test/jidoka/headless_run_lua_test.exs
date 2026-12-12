defmodule Jidoka.HeadlessRunLuaTest do
  use ExUnit.Case, async: false
  @moduletag :unit

  alias Jidoka.Agents.Actions.RunLua

  setup do
    Application.put_env(:jidoka, :lua_operations, %{
      "fixture.echo" => __MODULE__,
      "fixture.big" => __MODULE__
    })

    Application.put_env(:jidoka, :lua_grants, %{"reader" => ["fixture.echo", "fixture.big"]})

    on_exit(fn ->
      Application.delete_env(:jidoka, :lua_operations)
      Application.delete_env(:jidoka, :lua_grants)
    end)
  end

  def call("fixture.echo", %{"text" => text}, %{
        principal: {:agent, "reader"},
        turn_id: "turn",
        grants: grants
      }) do
    true = MapSet.member?(grants, "fixture.echo")
    {:ok, %{text: text}}
  end

  def call("fixture.big", _, _), do: {:ok, String.duplicate("x", 16_400)}

  test "uses the runtime principal and grant for registered calls" do
    script =
      ~S[local result, err = call("fixture.echo", '{"text":"allowed"}'); return result or err]

    assert {:ok,
            %{"text" => text, "lua_calls" => [%{"name" => "fixture.echo", "status" => "ok"}]}} =
             RunLua.run(%{script: script}, %{agent_id: "reader", turn_id: "turn"})

    assert JSON.decode!(text) == %{"text" => "allowed"}

    assert {:ok, %{"text" => "operation_denied_or_invalid_arguments", "lua_calls" => []}} =
             RunLua.run(%{script: script}, %{agent_id: "other", turn_id: "turn"})
  end

  test "rejects invalid identity, script, and output without calling the host" do
    caller = %{agent_id: "reader"}
    assert {:error, :invalid_lua_script_or_identity} = RunLua.run(%{script: "return 1"}, %{})
    assert {:error, :invalid_lua_script} = RunLua.run(%{script: <<255>>}, caller)
    assert {:error, :invalid_lua_script} = RunLua.run(%{script: "return ("}, caller)
    assert {:error, :invalid_lua_output} = RunLua.run(%{script: "return true"}, caller)

    assert {:ok, %{"text" => "invalid_arguments", "lua_calls" => []}} =
             RunLua.run(%{script: "local _, err = call() return err"}, caller)
  end

  test "bounds instructions, host calls, and output" do
    assert {:error, :lua_execution_failed} =
             RunLua.run(%{script: "while true do end"}, %{agent_id: "reader"})

    script = ~S[local result, err = call("fixture.big", "{}"); return result or err]

    assert {:ok, %{"text" => "operation_output_unavailable"}} =
             RunLua.run(%{script: script}, %{agent_id: "reader"})

    script =
      ~S[local err; for i = 1, 7 do local value; value, err = call("fixture.big", "{}") end; return err]

    assert {:ok, %{"text" => "call_limit", "lua_calls" => calls}} =
             RunLua.run(%{script: script}, %{agent_id: "reader"})

    assert length(calls) == 6
  end
end
