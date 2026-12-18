defmodule JidokaWeb.OperatorInventoryLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias AshAuthentication.Phoenix.Plug, as: AuthPlug
  alias JidokaLink, as: Link

  @moduletag authenticated: false
  @model "openai:gpt-5-mini"
  @agent "inventory-agent"
  @action "jidoka/chat/read-history"

  setup %{conn: conn} do
    Mimic.set_mimic_global()
    {:ok, owner} = register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "The Operator", @model, probe: fn @model -> :ok end)

    conn =
      conn |> init_test_session(%{}) |> AuthPlug.store_in_session(owner)

    %{conn: conn, owner: owner}
  end

  test "discovers Link schemas and applies the Operator's configured grants", %{
    conn: conn,
    owner: owner
  } do
    caller = self()
    assert {:ok, %{id: allowed}} = Link.chat({:create_group, owner, "Allowed room"})
    assert {:ok, %{id: denied}} = Link.chat({:create_group, owner, "Other room"})
    assert {:ok, %{id: hidden}} = Link.chat({:create_group, owner, "Hidden room"})
    assert {:ok, _room} = Link.chat({:add_agent, owner, allowed, "operator"})
    assert {:ok, _room} = Link.chat({:add_agent, owner, denied, "operator"})
    previous = Application.fetch_env!(:jidoka, :link_clients)
    on_exit(fn -> Application.put_env(:jidoka, :link_clients, previous) end)

    Application.put_env(:jidoka, :link_clients, [
      %{"id" => "operator", "grants" => %{"chat.post" => [allowed]}}
    ])

    script = """
    local page = assert(call("chat.rooms.list", {limit = 10}))
    local room_ids = {}
    for _, room in ipairs(page.rooms) do table.insert(room_ids, room.room_id) end
    local found = assert(call("catalog.search", {text = "chat.post"}))
    local op = found.items[1]
    assert(op.id == "chat.post" and op.arguments.retry_key == "string")
    local full = assert(call("catalog.search", {text = "chat.post", detail = "full"}))
    assert(full.items[1].input_schema.properties.retry_key ~= nil)
    local _, denied = call(op.id, {room_id = "#{denied}", text = "Forbidden", retry_key = "test"})
    local _, invalid = call(op.id, {room_id = "#{allowed}", text = "No retry key"})
    local _, unknown = call("authentication.agent_context", {})
    local posted = assert(call(op.id, {
      room_id = "#{allowed}", text = "Posted through Lua", retry_key = "test",
      options = {mention_agent_ids = {"inventory-agent"}}
    }))
    return {room_ids = room_ids, denied = denied, invalid = invalid, unknown = unknown,
            message_id = posted.message_id}
    """

    Mimic.expect(ReqLLM, :stream_text, 2, fn model, context, opts ->
      {reason, message} =
        case Enum.find(ReqLLM.Context.to_list(context), &(&1.role == :tool)) do
          nil ->
            messages = ReqLLM.Context.to_list(context)

            system =
              for %{role: :system, content: parts} <- messages, part <- parts, do: part.text

            send(caller, {:operator_setup, Enum.map(opts[:tools], & &1.name), Enum.join(system)})
            call = ReqLLM.ToolCall.new("link", "run_lua", JSON.encode!(%{script: script}))
            {:tool_calls, ReqLLM.Context.assistant("", tool_calls: [call])}

          %{metadata: %{tool_output: %{"text" => result}}} ->
            send(caller, {:link_result, JSON.decode!(result)})
            {:stop, ReqLLM.Context.assistant("Posted.")}
        end

      JidokaTest.InferenceStream.reply(model, context, reason, message)
    end)

    {:ok, view, _html} = live_dm(conn)
    view |> form("#chat-post", post: %{text: "Post to the allowed room."}) |> render_submit()
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:operator_setup, ["run_lua", "load_skill", "repair_with_history"], system},
                   5_000

    assert system =~ "under your own Operator identity"
    assert system =~ "Jidoka Live"
    assert system =~ ~s|call("chat.rooms.list", {limit = 10})|

    for operation <- ~w(catalog.search system.inventory chat.rooms.list chat.rooms.get
                         chat.history chat.search chat.message.get agents.get) do
      assert system =~ operation
    end

    assert_receive {:link_result,
                    %{
                      "room_ids" => room_ids,
                      "denied" => "forbidden",
                      "invalid" => "invalid_input",
                      "unknown" => "unknown_operation",
                      "message_id" => id
                    }},
                   5_000

    assert allowed in room_ids
    assert denied in room_ids
    refute hidden in room_ids

    assert {:ok, %{messages: [%{id: ^id, text: "Posted through Lua", author: %{id: "operator"}}]}} =
             Link.chat({:history, owner, allowed, {:room, []}})

    assert {:ok, %{messages: []}} = Link.chat({:history, owner, denied, {:room, []}})
  end

  test "offers the same single Lua tool in a group chat", %{
    conn: conn,
    owner: owner
  } do
    caller = self()

    Mimic.expect(ReqLLM, :generate_text, fn model, context, opts ->
      send(caller, {:group_tools, Enum.map(opts[:tools], & &1.name)})
      response(model, context, :stop, ReqLLM.Context.assistant("Group reply."))
    end)

    assert {:ok, %{id: room_id}} = Link.chat({:create_group, owner, "Group inventory"})
    assert {:ok, _room} = Link.chat({:add_agent, owner, room_id, "operator"})
    {:ok, view, _html} = live(conn, ~p"/chat/#{room_id}")

    view
    |> form("#chat-post", post: %{text: "@op List the Agents and Actions available in Jidoka."})
    |> render_submit()

    assert :ok = Link.chat({:subscribe, owner, room_id})
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:group_tools, ["run_lua"]}, 5_000
    assert_receive {:chat_changed, ^room_id}, 5_000

    assert {:ok, %{messages: [%{id: message_id}, %{id: reply_id, author: %{id: "operator"}}]}} =
             Link.chat({:history, owner, room_id, {:room, []}})

    assert_push_event(
      view,
      "chat:updated",
      %{room_id: ^room_id, last_message_id: ^reply_id},
      5_000
    )

    assert has_element?(view, "#messages-#{reply_id}", "Group reply.")
    refute has_element?(view, "button[phx-click=show-lua-calls]")
    refute has_element?(view, "#chat-lua-calls")

    assert {:error, :room_not_found} =
             Link.chat({:operator_lua_calls, owner, room_id, message_id})
  end

  test "shows Lua inventory JSON after a full-length Operator DM with history", %{
    conn: conn,
    owner: owner
  } do
    caller = self()

    assert {:ok, _revision} =
             Jidoka.create_agent(
               JidokaTest.DefinitionFixtures.document(@agent, "Inventory Agent")
             )

    assert {:ok, %{id: dm_id}} = Link.chat({:open_agent_dm, owner, "operator"})

    for index <- 1..3 do
      assert {:ok, _message} =
               Link.chat(
                 {:post, {:agent, "operator"}, dm_id, %{text: String.duplicate("History. ", 100)},
                  "inventory-history-#{index}"}
               )
    end

    ending = "\nRead to the end ✓"
    request = "Use Lua to combine an Agent ID with an Action ID.\n"
    prompt = String.pad_trailing(request, 16_000 - byte_size(ending), "x") <> ending

    script = """
    local agents = assert(call("system.inventory", {section = "agents", offset = 0}))
    local actions = assert(call("system.inventory", {section = "actions", offset = 0}))
    for _, action in ipairs(actions.items) do
      if action.id == "#{@action}" then
        return {agent = agents.items[1].id, action = action.id}
      end
    end
    return "Action missing."
    """

    invalid_script = "local ="

    Mimic.expect(ReqLLM, :stream_text, 2, fn model, context, opts ->
      {reason, message} =
        case Enum.find(ReqLLM.Context.to_list(context), &(&1.role == :tool)) do
          nil ->
            assert %{content: [%{text: input}]} =
                     Enum.find(ReqLLM.Context.to_list(context), &(&1.role == :user))

            [_, packet] = String.split(input, "\n", parts: 2)

            assert %{"trigger" => %{"text" => ^prompt, "truncated?" => false}} =
                     Jason.decode!(packet)

            send(caller, {:lua_tools, Enum.map(opts[:tools], & &1.name)})

            call =
              ReqLLM.ToolCall.new(
                "inventory-lua",
                "run_lua",
                JSON.encode!(%{script: script})
              )

            invalid =
              ReqLLM.ToolCall.new(
                "invalid-lua",
                "run_lua",
                JSON.encode!(%{script: invalid_script})
              )

            {:tool_calls, ReqLLM.Context.assistant("", tool_calls: [call, invalid])}

          %{tool_call_id: "inventory-lua", metadata: %{tool_output: output}} ->
            json = Map.fetch!(output, "text")
            send(caller, {:lua_result, json, self()})

            receive do
              :finish_lua_reply -> :ok
            after
              5_000 -> flunk("The Lua call was not inspected while the reply was pending.")
            end

            {:stop, ReqLLM.Context.assistant("```json\n#{json}\n```")}
        end

      JidokaTest.InferenceStream.reply(model, context, reason, message)
    end)

    {:ok, view, _html} = live_dm(conn)

    view
    |> form("#chat-post", post: %{text: prompt})
    |> render_submit()

    refute_patched(view)
    assert :ok = Link.chat({:subscribe, owner, dm_id})
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:lua_tools, ["run_lua", "load_skill", "repair_with_history"]}, 5_000
    assert_receive {:lua_result, json, inference}, 5_000
    assert Jason.decode!(json) == %{"agent" => @agent, "action" => @action}

    assert {:ok, %{messages: before_reply}} = Link.chat({:history, owner, dm_id, {:room, []}})
    assert %{id: message_id, author: %{kind: :human}} = List.last(before_reply)

    refute has_element?(view, "#chat-lua-calls")
    view |> element("#chat-show-lua-#{message_id}") |> render_click()
    assert has_element?(view, "#chat-lua-calls summary [role=status]", "Completed")
    assert has_element?(view, "#chat-lua-calls summary [role=status]", "Failed")
    assert has_element?(view, "#chat-lua-calls [data-lua=script]", "local agents = assert")
    assert has_element?(view, "#chat-lua-calls [data-lua=output]", json)
    assert has_element?(view, "#chat-lua-calls [data-lua=error]", "invalid_lua_script")
    send(inference, :finish_lua_reply)
    assert_receive {:chat_changed, ^dm_id}, 5_000

    assert {:ok, %{messages: messages}} = Link.chat({:history, owner, dm_id, {:room, []}})

    assert [%{id: ^message_id}, %{id: reply_id, author: %{id: "operator"}}] =
             Enum.take(messages, -2)

    assert_push_event(view, "chat:updated", %{room_id: ^dm_id, last_message_id: ^reply_id})
    assert has_element?(view, "#chat #messages-#{reply_id} pre code", json)

    {:ok, reloaded, _html} = live_dm(conn)
    refute has_element?(reloaded, "#chat-lua-calls")
    reloaded |> element("#chat-show-lua-#{message_id}") |> render_click()
    assert has_element?(reloaded, "#chat-lua-calls [data-lua=script]", "local agents = assert")
    assert has_element?(reloaded, "#chat-lua-calls [data-lua=output]", json)
    assert has_element?(reloaded, "#chat-lua-calls [data-lua=error]", "invalid_lua_script")

    assert {:error, :room_not_found} =
             Link.chat({:operator_lua_calls, {:agent, "operator"}, dm_id, message_id})

    assert {:error, :room_not_found} =
             Link.chat({:operator_lua_calls, {:human, Ash.UUID.generate()}, dm_id, message_id})
  end

  defp response(model, context, reason, message) do
    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: reason,
       message: message
     }}
  end
end
