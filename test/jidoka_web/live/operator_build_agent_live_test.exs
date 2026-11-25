defmodule JidokaWeb.OperatorBuildAgentLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias JidokaLink, as: Link
  alias JidokaTest.InferenceStream
  alias ReqLLM.{Context, ToolCall}

  @moduletag authenticated: false
  @agent "notes-summarizer"
  @model "openai:gpt-5-mini"
  @prompt "Summarize only the notes the user gives you."

  setup %{conn: conn} do
    Mimic.set_mimic_global()
    {:ok, owner} = register_incomplete_user()

    assert {:ok, _setup} =
             Jidoka.finish_onboarding(owner, "The Operator", @model, probe: fn @model -> :ok end)

    previous = Application.fetch_env!(:jidoka, :operator_agent_ids)
    Application.put_env(:jidoka, :operator_agent_ids, [@agent])
    on_exit(fn -> Application.put_env(:jidoka, :operator_agent_ids, previous) end)

    conn =
      conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

    %{conn: conn, owner: owner}
  end

  test "loads the skill, creates and activates through Lua, and replies in the new Agent DM", %{
    conn: conn,
    owner: owner
  } do
    caller = self()

    script = """
    local spec = {id = "#{@agent}", name = "Notes Summarizer", prompt = "#{@prompt}"}
    local saved = assert(call("agents.create_chat", spec))
    local started = assert(call("agents.activate", {
      id = saved.id, definition_version = saved.definition_version
    }))
    local status = assert(call("agents.status", {id = saved.id}))
    assert(started.definition_version == status.definition_version)
    return status
    """

    Mimic.expect(ReqLLM, :stream_text, 3, fn model, context, opts ->
      {reason, message} =
        case List.last(Context.to_list(context)) do
          %{role: :tool, tool_call_id: "build-skill", metadata: %{tool_output: output}} ->
            assert output["name"] == "build-agent"
            assert output["instructions"] =~ "agents.create_chat"
            assert output["instructions"] =~ "agents.activate"
            {:tool_calls, tool_message("create-notes-agent", "run_lua", %{script: script})}

          %{role: :tool, tool_call_id: "create-notes-agent", metadata: %{tool_output: output}} ->
            send(caller, {:created, JSON.decode!(output["text"])})
            {:stop, Context.assistant("Notes Summarizer is active.")}

          %{role: :user} ->
            assert Enum.map(opts[:tools], & &1.name) == ["run_lua", "load_skill"]

            assert Enum.find(opts[:tools], &(&1.name == "load_skill")).description =~
                     "build-agent"

            refute Enum.find(opts[:tools], &(&1.name == "load_skill")).description =~
                     "web-browsing"

            {:tool_calls, tool_message("build-skill", "load_skill", %{name: "build-agent"})}
        end

      InferenceStream.reply(model, context, reason, message)
    end)

    reply = "The launch moved to Friday. Priya owns the release notes."

    Mimic.expect(ReqLLM, :generate_text, fn model, context, opts ->
      assert opts[:tools] in [nil, []]

      assert Enum.any?(Context.to_list(context), fn
               %{role: :system, content: parts} -> Enum.any?(parts, &(&1.text == @prompt))
               _message -> false
             end)

      response(model, context, :stop, Context.assistant(reply))
    end)

    assert {:ok, %{id: operator_room}} = Link.chat({:open_agent_dm, owner, "operator"})
    {:ok, operator, _html} = live(conn, ~p"/agents/operator")
    assert :ok = Link.chat({:subscribe, owner, operator_room})

    operator
    |> form("#chat-post", post: %{text: "Create and start Notes Summarizer."})
    |> render_submit()

    assert_receive {:chat_changed, ^operator_room}, 5_000
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:created,
                    %{
                      "id" => @agent,
                      "definition_version" => 1,
                      "saved_definition_version" => 1,
                      "residency" => "active"
                    }},
                   5_000

    assert_receive {:chat_changed, ^operator_room}, 5_000
    assert has_element?(operator, "#chat-lua-calls .chat-lua-output", ~s("residency":"active"))
    assert {:ok, [%{definition_version: 1}]} = Jidoka.agent_definition_history(@agent)

    assert {:ok, %{id: room}} = Link.chat({:open_agent_dm, owner, @agent})
    operator |> element("#chat-new-dm") |> render_click()
    assert has_element?(operator, ~s(#chat-open-dm option[value="#{@agent}"]), "Notes Summarizer")
    operator |> form("#chat-open-dm", direct: %{agent: @agent}) |> render_submit()
    assert_patch(operator, ~p"/chat/#{room}")
    assert :ok = Link.chat({:subscribe, owner, room})

    operator
    |> form("#chat-post", post: %{text: "Launch Friday. Priya will write the release notes."})
    |> render_submit()

    assert_receive {:chat_changed, ^room}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000

    assert {:ok, %{messages: [root, %{id: reply_id, author: %{id: @agent}, text: ^reply}]}} =
             Link.chat({:history, owner, room, {:room, []}})

    thread = ~p"/chat/#{room}?#{%{thread: root.id}}"
    assert_patch(operator, thread)

    assert {:ok, reopened, _html} = live(conn, thread)
    assert has_element?(reopened, "#chat-transcript #messages-#{reply_id}", reply)
  end

  test "checks saved state and resumes activation after a Lua timeout", %{owner: owner} do
    alias Jidoka.Agents.Operator.RunLua

    assert {:ok, %{id: dm}} = Link.chat({:open_agent_dm, owner, "operator"})
    Jidoka.StorageCase.start_chat_runtime!()
    context = %{agent_id: "operator", jidoka_operator_dm_id: dm}

    script = """
    local saved = assert(call("agents.create_chat", {
      id = "#{@agent}", name = "Notes Summarizer", prompt = "#{@prompt}"
    }))
    return assert(call("agents.activate", {
      id = saved.id, definition_version = saved.definition_version
    }))
    """

    lock = {{Jidoka.Runtime, {:agent, @agent}}, self()}
    assert :global.set_lock(lock, [node()])

    try do
      assert {:error, :lua_timeout} = RunLua.run(%{script: script}, context)
    after
      :global.del_lock(lock, [node()])
    end

    status = ~s|return assert(call("agents.status", {id = "#{@agent}"}))|
    assert {:ok, %{"text" => text}} = RunLua.run(%{script: status}, context)
    assert %{"saved_definition_version" => 1, "residency" => "inactive"} = JSON.decode!(text)

    assert {:ok, %{"text" => text}} = RunLua.run(%{script: script}, context)
    assert %{"definition_version" => 1, "residency" => "active"} = JSON.decode!(text)
    assert {:ok, [%{definition_version: 1}]} = Jidoka.agent_definition_history(@agent)
  end

  test "denies the create and activate commands in group chat and without an exact grant", %{
    conn: conn,
    owner: owner
  } do
    caller = self()
    assert {:ok, %{id: group}} = Link.chat({:create_group, owner, "Build requests"})
    assert {:ok, _room} = Link.chat({:add_agent, owner, group, "operator"})

    script = """
    local _, create = call("agents.create_chat", {
      id = "#{@agent}", name = "Notes Summarizer", prompt = "#{@prompt}"
    })
    local _, start = call("agents.activate", {id = "#{@agent}", definition_version = 1})
    local _, status = call("agents.status", {id = "#{@agent}"})
    return {create = create, start = start, status = status}
    """

    Mimic.expect(ReqLLM, :generate_text, 2, fn model, context, opts ->
      assert Enum.map(opts[:tools], & &1.name) == ["run_lua"]

      case List.last(Context.to_list(context)) do
        %{role: :tool, metadata: %{tool_output: output}} ->
          send(caller, {:group_result, JSON.decode!(output["text"])})
          response(model, context, :stop, Context.assistant("Link denied the request."))

        %{role: :user} ->
          response(
            model,
            context,
            :tool_calls,
            tool_message("group-build", "run_lua", %{script: script})
          )
      end
    end)

    {:ok, view, _html} = live(conn, ~p"/chat/#{group}")
    assert :ok = Link.chat({:subscribe, owner, group})

    view
    |> form("#chat-post", post: %{text: "@op Create and start Notes Summarizer."})
    |> render_submit()

    assert_receive {:chat_changed, ^group}, 5_000
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:group_result,
                    %{"create" => "forbidden", "start" => "forbidden", "status" => "forbidden"}},
                   5_000

    assert_receive {:chat_changed, ^group}, 5_000
    assert {:error, :agent_not_found} = Jidoka.get_agent_definition(@agent)

    assert {:ok, %{id: dm}} = Link.chat({:open_agent_dm, owner, "operator"})

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(dm, "agents.create_chat", %{
               "id" => "ungranted",
               "name" => "Ungranted",
               "prompt" => @prompt
             })

    assert {:error, %{"code" => "forbidden"}} =
             Link.operator_call(nil, "agents.activate", %{
               "id" => @agent,
               "definition_version" => 1
             })
  end

  defp tool_message(id, name, args) do
    Context.assistant("", tool_calls: [ToolCall.new(id, name, JSON.encode!(args))])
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
