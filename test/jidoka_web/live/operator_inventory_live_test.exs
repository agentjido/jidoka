defmodule JidokaWeb.OperatorInventoryLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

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
      conn |> init_test_session(%{}) |> AshAuthentication.Phoenix.Plug.store_in_session(owner)

    %{conn: conn, owner: owner}
  end

  test "lists Agents and Actions through Link from the Operator DM", %{conn: conn, owner: owner} do
    caller = self()

    assert {:ok, _revision} =
             Jidoka.create_agent(
               JidokaTest.DefinitionFixtures.document(@agent, "Inventory Agent")
             )

    Mimic.expect(ReqLLM, :generate_text, 2, fn model, context, opts ->
      results = Enum.filter(ReqLLM.Context.to_list(context), &(&1.role == :tool))

      case results do
        [] ->
          send(caller, {:inventory_tools, Enum.map(opts[:tools], & &1.name)})

          calls = [
            ReqLLM.ToolCall.new("agents", "inspect_system", ~s({"section":"agents"})),
            ReqLLM.ToolCall.new("actions", "inspect_system", ~s({"section":"actions","offset":0}))
          ]

          response(model, context, :tool_calls, ReqLLM.Context.assistant("", tool_calls: calls))

        results ->
          for %{tool_call_id: id, metadata: %{tool_output: output}} <- results do
            send(caller, {:inventory_result, id, output})
          end

          ids =
            for %{metadata: %{tool_output: %{"items" => items}}} <- results,
                %{"id" => id} <- items,
                id in [@agent, @action],
                do: id

          response(model, context, :stop, ReqLLM.Context.assistant(Enum.join(ids, ", ")))
      end
    end)

    assert {:ok, %{id: dm_id}} = Link.chat({:open_agent_dm, owner, "operator"})
    {:ok, view, _html} = live(conn, ~p"/agents/operator")

    view
    |> form("#chat-post", post: %{text: "List the Agents and Actions available in Jidoka."})
    |> render_submit()

    assert "/agents/operator?thread=" <> root = assert_patch(view)
    assert :ok = Link.chat({:subscribe, owner, dm_id})
    Jidoka.StorageCase.start_chat_runtime!()

    assert_receive {:inventory_tools, tool_names}, 5_000
    assert "inspect_system" in tool_names
    assert_receive {:inventory_result, "agents", %{"items" => agents}}, 5_000
    assert %{"id" => @agent, "name" => "Inventory Agent", "definition_version" => 1} in agents
    assert %{"id" => "operator", "name" => "The Operator", "definition_version" => 1} in agents
    assert_receive {:inventory_result, "actions", %{"items" => actions}}, 5_000
    assert Enum.any?(actions, &match?(%{"id" => @action, "vsn" => 1}, &1))
    assert_receive {:chat_changed, ^dm_id}, 5_000

    assert {:ok, %{messages: [%{id: reply_id, author: %{id: "operator"}}]}} =
             Link.chat({:history, owner, dm_id, {:thread, root, []}})

    assert_push_event(view, "chat:updated", %{room_id: ^dm_id, last_message_id: ^reply_id})
    assert has_element?(view, "#operator-chat #messages-#{reply_id}", @agent)
    assert has_element?(view, "#operator-chat #messages-#{reply_id}", @action)
  end

  test "does not offer the inventory tool to The Operator in a group chat", %{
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

    assert_receive {:group_tools, tool_names}, 5_000
    assert "read_chat_history" in tool_names
    refute "inspect_system" in tool_names
    assert_receive {:chat_changed, ^room_id}, 5_000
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
