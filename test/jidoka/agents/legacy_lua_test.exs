defmodule Jidoka.Agents.LegacyLuaUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Agents.Operator.{Memory, RunInventoryLua}
  alias Jidoka.Runtime.ChatReplyStream

  @moduletag :unit

  @room "room_review"
  @context %{
    agent_id: "operator",
    jidoka_operator_dm_id: @room,
    turn_id: "reply_review",
    jido_tool_call_id: "call-1"
  }

  test "retains the approved Link request and call limit for saved Agent checkpoints" do
    set_mimic_global()

    expect(JidokaLink, :operator_call, 8, fn @room, "catalog.search", input, context ->
      assert input == %{"text" => "review", "detail" => "summary"}
      assert context == %{turn_id: "reply_review", jido_tool_call_id: "call-1"}
      {:ok, %{"count" => 1}}
    end)

    script = """
    local sent = 0
    for i = 1, 8 do
      local result = call("catalog.search", {text = "review"})
      sent = sent + result.count
    end
    local result, code = call("catalog.search", {text = "review"})
    return {sent = sent, code = code, rejected = result == nil}
    """

    assert {:ok, %{"text" => text}} = RunInventoryLua.run(%{script: script}, @context)
    assert Jason.decode!(text) == %{"sent" => 8, "code" => "call_limit", "rejected" => true}
  end

  test "returns Link errors as Lua values and preserves explicit detail" do
    set_mimic_global()

    expect(JidokaLink, :operator_call, fn @room, "catalog.search", %{"detail" => "schema"}, _ ->
      {:error, %{"code" => "forbidden", "details" => "private"}}
    end)

    expect(JidokaLink, :operator_call, fn @room, "agent.read", %{}, _ ->
      {:error, :not_found}
    end)

    script = """
    local _, first = call("catalog.search", {detail = "schema"})
    local _, second = call("agent.read", {})
    local _, invalid = call(10, {})
    return {first, second, invalid}
    """

    assert {:ok, %{"text" => text}} = RunInventoryLua.run(%{script: script}, @context)
    assert Jason.decode!(text) == ["forbidden", "not_found", "invalid_input"]
  end

  test "generates scoped note directives and exposes matching progress events" do
    note = Memory.remember(@room, "owner-note", "First")
    directive = Memory.remember(@room, "owner-note", "Edited")
    other = Memory.remember("other-room", "owner-note", "Different")
    notes = [%{key: note.key, value: note.value}, %{key: other.key, value: other.value}]

    dispatch =
      ChatReplyStream.dispatch("owner", %{
        id: "reply_review",
        room_id: @room,
        trigger_id: "post-1"
      })

    context =
      Map.merge(@context, %{agent_state: %{memory: %{notes: notes}}, jido_ai_dispatch: dispatch})

    expect(Jidoka.Chat, :publish_reply_progress, fn "owner",
                                                    @room,
                                                    "reply_review",
                                                    {:lua_call, "post-1",
                                                     %{id: id, status: :running}} ->
      send(self(), {:call_started, id})
      :ok
    end)

    expect(Jidoka.Chat, :publish_reply_progress, fn "owner",
                                                    @room,
                                                    "reply_review",
                                                    {:lua_call, "post-1",
                                                     %{
                                                       id: id,
                                                       status: :ok,
                                                       output: text,
                                                       duration_ms: time
                                                     }} ->
      assert_received {:call_started, ^id}
      assert is_integer(time) and time >= 0
      assert Jason.decode!(text) == %{"before" => "First", "saved" => true}
      :ok
    end)

    script = """
    local old = recall_note("owner-note")
    local edit = remember_note("owner-note", "Edited")
    return {before = old.text, saved = edit.saved}
    """

    assert {:ok, %{"text" => text}, [^directive]} =
             RunInventoryLua.run(%{script: script}, context)

    assert Jason.decode!(text) == %{"before" => "First", "saved" => true}
  end

  test "keeps prior validation and output errors for stored Lua Actions" do
    assert {:error, :invalid_lua_script} = RunInventoryLua.run(%{script: "return {"}, @context)
    assert {:error, :invalid_lua_script} = RunInventoryLua.run(%{script: <<255>>}, @context)
    assert {:error, :invalid_lua_output} = RunInventoryLua.run(%{script: "return true"}, @context)

    assert {:error, :operator_identity_required} =
             RunInventoryLua.run(%{script: "return 1"}, %{agent_id: "reviewer"})

    assert {:ok, %{"text" => text}} =
             RunInventoryLua.run(
               %{script: "local _, err = remember_note(1, false); return err"},
               @context
             )

    assert text == "invalid_input"
  end
end
