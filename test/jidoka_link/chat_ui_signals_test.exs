defmodule JidokaLinkTest.ChatUISignalsTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal

  @owner {:human, "link-ui-owner"}

  test "creates a group only with the caller's grant" do
    operation = "chat.rooms.create"
    input = %{"title" => "Support"}

    assert %{"error" => %{"code" => "forbidden"}} =
             request(context([]), operation, "command", input)

    assert %{"result" => %{"room_id" => room_id, "title" => "Support", "kind" => "group"}} =
             request(context([{operation, elem(@owner, 1)}]), operation, "command", input)

    assert {:ok, %{id: ^room_id, owner: @owner}} = JidokaLink.chat({:get, @owner, room_id})
  end

  test "reopens the same direct room and rejects unknown Agents" do
    agent_id = saved_agent()
    operation = "chat.rooms.open_dm"
    context = context([{operation, agent_id}, {operation, "missing"}])
    input = %{"agent_id" => agent_id}

    assert %{"result" => %{"room_id" => id, "kind" => "dm"}} =
             request(context, operation, "command", input)

    assert %{"result" => %{"room_id" => ^id}} = request(context, operation, "command", input)

    assert %{"error" => %{"code" => "agent_not_found"}} =
             request(context, operation, "command", %{"agent_id" => "missing"})
  end

  test "only the room owner can add a saved Agent" do
    agent_id = saved_agent()
    {:ok, room} = JidokaLink.chat({:create_group, @owner, "Shared work"})
    operation = "chat.rooms.add_agent"
    input = %{"agent_id" => agent_id, "room_id" => room.id}
    context = context([{operation, room.id}])

    assert %{"error" => %{"code" => "room_not_found"}} =
             request(%{context | principal: {:human, "other-owner"}}, operation, "command", input)

    assert %{"result" => %{"participants" => participants}} =
             request(context, operation, "command", input)

    assert %{"kind" => "agent", "id" => agent_id} in participants
  end

  test "searches room messages only for a room member" do
    {:ok, room} = JidokaLink.chat({:create_group, @owner, "Search"})
    {:ok, post} = JidokaLink.chat({:post, @owner, room.id, %{text: "Project seedling"}, "post"})
    operation = "chat.search"
    input = %{"terms" => "seedling", "room_id" => room.id}
    context = context([{operation, room.id}])
    id = post.id

    assert %{"result" => %{"messages" => [%{"message_id" => ^id}], "next" => nil}} =
             request(context, operation, "query", input)

    assert %{"error" => %{"code" => "room_not_found"}} =
             request(%{context | principal: {:human, "other-owner"}}, operation, "query", input)
  end

  test "reads the complete saved message through its room grant" do
    {:ok, room} = JidokaLink.chat({:create_group, @owner, "Message details"})
    text = String.duplicate("Look here. ", 120)
    {:ok, post} = JidokaLink.chat({:post, @owner, room.id, %{text: text}, "post"})
    operation = "chat.message.get"
    input = %{"message_id" => post.id, "room_id" => room.id}

    assert %{"result" => %{"text" => ^text, "truncated" => false}} =
             request(context([{operation, room.id}]), operation, "query", input)

    assert %{"error" => %{"code" => "forbidden"}} =
             request(context([]), operation, "query", input)
  end

  test "publishes a text post into a thread and preserves retry identity" do
    {:ok, room} = JidokaLink.chat({:create_group, @owner, "Thread posts"})
    context = context([{"chat.post", room.id}])

    assert {:ok, %{"message_id" => root}} =
             JidokaLink.chat(context, {:post, room.id, "Root", "root"})

    input = %{
      "room_id" => room.id,
      "text" => "A thread reply",
      "retry_key" => "reply",
      "options" => %{"thread_id" => root}
    }

    assert %{"result" => %{"message_id" => id}} = request(context, "chat.post", "command", input)
    assert %{"result" => %{"message_id" => ^id}} = request(context, "chat.post", "command", input)

    read_context = context([{"chat.history", room.id}])

    assert {:ok, %{"root" => %{"message_id" => ^root}, "messages" => [%{"message_id" => ^id}]}} =
             JidokaLink.chat(read_context, {:history, room.id, %{"thread_id" => root}})

    assert {:ok, %{"messages" => [%{"message_id" => ^root, "reply_count" => 1}]}} =
             JidokaLink.chat(read_context, {:history, room.id, %{"timeline" => true}})
  end

  defp saved_agent do
    id = "link-ui-agent"
    document = JidokaTest.DefinitionFixtures.document(id, "Room Agent")
    assert {:ok, _revision} = JidokaLink.agents({:create_document, document})
    id
  end

  defp context(grants), do: %{principal: @owner, grants: MapSet.new(grants)}

  defp request(context, operation, kind, data) do
    signal =
      Signal.new!("jidoka.link.#{kind}.#{operation}", data,
        source: "/test/chat-ui",
        dataschema: "urn:jidoka:link:#{operation}:1"
      )

    assert {:ok, reply} = JidokaLink.handle(context, signal)
    reply.data
  end
end
