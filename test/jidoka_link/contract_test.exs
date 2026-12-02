defmodule JidokaLinkTest.ContractTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jido.Signal.Codec

  @operations ~w(agents.create agents.get agents.revise)

  test "search returns only registered operations that the caller can use" do
    ctx = context(for id <- @operations, do: {id, "research"})

    assert %{"items" => items} = success(ctx, "query", "catalog.search", %{})

    assert Enum.map(items, & &1["id"]) ==
             ~w(catalog.search agents.get agents.create agents.revise)

    assert %{"items" => [create]} =
             success(ctx, "query", "catalog.search", %{"kind" => "command", "text" => "BLANK"})

    assert create["id"] == "agents.create"
    assert create["type"] == "jidoka.link.command.agents.create"
    assert create["dataschema"] == "urn:jidoka:link:agents.create:1"
    assert Enum.sort(create["input_schema"]["required"]) == ~w(id name)

    assert %{"items" => [summary]} =
             success(ctx, "query", "catalog.search", %{
               "detail" => "summary",
               "text" => "agents.get"
             })

    assert summary == %{
             "id" => "agents.get",
             "kind" => "query",
             "description" => summary["description"],
             "arguments" => %{"id" => "string"},
             "required" => ["id"]
           }

    assert %{"items" => [%{"id" => "catalog.search"}]} =
             success(context([]), "query", "catalog.search", %{})
  end

  test "creates, reads, and revises a stored definition through versioned JSON Signals" do
    ctx = context(for id <- @operations, do: {id, "research"})

    assert %{"stream_version" => 1, "document" => document} =
             original =
             success(ctx, "command", "agents.create", %{"id" => "research", "name" => "Research"})

    assert original == success(ctx, "query", "agents.get", %{"id" => "research"})

    input = %{
      "id" => "research",
      "document" => Map.put(document, "name", "Research desk"),
      "expected_stream_version" => 1
    }

    assert %{"stream_version" => 2, "document" => %{"name" => "Research desk"}} =
             revised = success(ctx, "command", "agents.revise", input)

    assert revised == success(ctx, "command", "agents.revise", input)
    assert revised == success(ctx, "query", "agents.get", %{"id" => "research"})

    assert %{"status" => "error", "error" => error} =
             call(ctx, "command", "agents.revise", %{input | "document" => document})

    assert error == %{"code" => "agent_stream_conflict", "current_stream_version" => 2}
  end

  test "a chat Agent can be saved and started with separate exact grants" do
    Jidoka.StorageCase.start_chat_runtime!()
    id = "notes-summarizer"

    create = %{
      "id" => id,
      "name" => "Notes Summarizer",
      "model" => "openai:gpt-5-mini",
      "prompt" => "Summarize the user's notes."
    }

    activation = %{"id" => id, "definition_version" => 1}
    query = %{"id" => id}
    author = context([{"agents.create_chat", id}])
    runtime = context([{"agents.activate", id}, {"agents.status", id}])

    assert error_code(call(context([]), "command", "agents.create_chat", create)) == "forbidden"
    assert error_code(call(runtime, "command", "agents.create_chat", create)) == "forbidden"
    assert error_code(call(author, "command", "agents.activate", activation)) == "forbidden"
    assert error_code(call(author, "query", "agents.status", query)) == "forbidden"
    assert error_code(call(runtime, "query", "agents.status", query)) == "agent_not_found"

    assert %{"id" => ^id, "definition_version" => 1} =
             saved = success(author, "command", "agents.create_chat", create)

    assert saved == success(author, "command", "agents.create_chat", create)

    assert error_code(
             call(author, "command", "agents.create_chat", %{create | "name" => "Other"})
           ) ==
             "agent_already_exists"

    assert %{"residency" => "inactive", "saved_definition_version" => 1} =
             success(runtime, "query", "agents.status", query)

    assert error_code(
             call(runtime, "command", "agents.activate", %{activation | "definition_version" => 2})
           ) ==
             "agent_definition_version_not_found"

    assert %{"residency" => "active", "definition_version" => 1} =
             started = success(runtime, "command", "agents.activate", activation)

    assert started == success(runtime, "command", "agents.activate", activation)

    assert %{"residency" => "active", "definition_version" => 1, "saved_definition_version" => 1} =
             success(runtime, "query", "agents.status", query)
  end

  test "inventory requires a grant for the caller" do
    without_grant = %{principal: {:agent, "operator"}, grants: MapSet.new()}
    wrong_target = %{without_grant | grants: MapSet.new([{"system.inventory", "other"}])}
    wrong_operation = %{without_grant | grants: MapSet.new([{"agents.get", "operator"}])}

    for section <- ["agents", "actions"],
        ctx <- [without_grant, wrong_target, wrong_operation] do
      input = %{"section" => section, "offset" => 0}
      assert error_code(call(ctx, "query", "system.inventory", input)) == "forbidden"
    end

    assert %{"items" => []} =
             success(without_grant, "query", "catalog.search", %{"text" => "system.inventory"})
  end

  test "inventory returns bounded pages of Agent summaries" do
    for index <- 10..20 do
      id = "inventory-#{index}"

      writer = context([{"agents.create", id}])
      assert {:ok, %{"id" => ^id}} = JidokaLink.agents(writer, {:create_blank, id, id})
    end

    ctx = context([{"system.inventory", "link-client"}])
    input = %{"section" => "agents", "offset" => 0}

    assert %{"items" => first_page, "next_offset" => 10} =
             success(ctx, "query", "system.inventory", input)

    expected =
      for index <- 10..19 do
        id = "inventory-#{index}"
        %{"id" => id, "name" => id, "definition_version" => 1}
      end

    assert first_page == expected

    assert %{
             "items" => [
               %{"id" => "inventory-20", "name" => "inventory-20", "definition_version" => 1}
             ],
             "next_offset" => nil
           } = success(ctx, "query", "system.inventory", %{input | "offset" => 10})

    assert error_code(call(ctx, "query", "system.inventory", %{input | "offset" => -1})) ==
             "invalid_input"
  end

  test "dispatch rejects unknown types, unsupported schemas, and invalid input" do
    ctx = context([{"agents.create", "research"}])
    input = %{"id" => "research", "name" => "Research"}

    assert error_code(call(ctx, "command", "agents.delete", input)) == "unknown_operation"
    assert error_code(call(ctx, "command", "agents.create", input, 2)) == "unknown_operation"

    assert error_code(call(ctx, "command", "agents.create", %{"id" => "research"})) ==
             "invalid_input"

    assert error_code(call(ctx, "command", "agents.create", %{input | "name" => 3})) ==
             "invalid_input"
  end

  test "Agent operations use the same data and access checks through the facade and Signals" do
    ctx = context(for id <- @operations, do: {id, "research"})

    assert {:ok, %{"stream_version" => 1, "document" => original} = created} =
             JidokaLink.agents(ctx, {:create_blank, "research", "Research"})

    assert created == success(ctx, "query", "agents.get", %{"id" => "research"})
    assert {:ok, ^created} = JidokaLink.agents(ctx, {:get, "research"})

    document = Map.put(original, "name", "Research desk")
    request = {:revise, "research", document, 1}
    input = %{"id" => "research", "document" => document, "expected_stream_version" => 1}
    other_agent = context([{"agents.revise", "other"}])

    assert {:error, %{"code" => "forbidden"} = denied} = JidokaLink.agents(other_agent, request)

    assert %{"status" => "error", "error" => ^denied} =
             call(other_agent, "command", "agents.revise", input)

    assert {:error, %{"code" => "invalid_input"} = invalid} =
             JidokaLink.agents(ctx, {:revise, "research", document, 0})

    assert %{"status" => "error", "error" => ^invalid} =
             call(ctx, "command", "agents.revise", %{input | "expected_stream_version" => 0})

    assert {:ok, %{"stream_version" => 2} = revised} = JidokaLink.agents(ctx, request)
    assert revised == success(ctx, "query", "agents.get", %{"id" => "research"})

    stale = {:revise, "research", original, 1}

    assert {:error,
            %{"code" => "agent_stream_conflict", "current_stream_version" => 2} = conflict} =
             JidokaLink.agents(ctx, stale)

    assert %{"status" => "error", "error" => ^conflict} =
             call(ctx, "command", "agents.revise", %{input | "document" => original})
  end

  test "the trusted context scopes grants to both the operation and target" do
    writer = context([{"agents.create", "research"}])
    reader = context([{"agents.get", "research"}])
    input = %{"id" => "research", "name" => "Research"}

    assert error_code(call(reader, "command", "agents.create", input)) == "forbidden"

    assert error_code(call(writer, "command", "agents.create", %{input | "id" => "other"})) ==
             "forbidden"

    assert error_code(call(writer, "command", "agents.create", Map.put(input, "grants", []))) ==
             "invalid_input"

    assert error_code(call(reader, "query", "agents.get", %{"id" => "research"})) ==
             "agent_not_found"

    assert %{"id" => "research"} = success(writer, "command", "agents.create", input)
    assert %{"id" => "research"} = success(reader, "query", "agents.get", %{"id" => "research"})
  end

  test "the published facade accepts only registered selectors with the declared argument count" do
    ctx = context([{"agents.get", "research"}])

    assert {:error, %{"code" => "invalid_input"}} = JidokaLink.agents(ctx, :get)

    assert {:error, %{"code" => "invalid_input"}} =
             JidokaLink.agents(ctx, {:get, "research", "extra"})

    assert {:error, %{"code" => "unknown_operation"}} = JidokaLink.agents(ctx, :list)

    assert {:error, %{"code" => "unknown_operation"}} =
             JidokaLink.agents(ctx, {:delete, "research"})
  end

  test "Link rejects calls without a trusted context or a valid Signal envelope" do
    signal = request("query", "catalog.search", %{}, 1)

    assert {:error, :invalid_context} = JidokaLink.handle(%{"principal" => "owner"}, signal)
    assert {:error, :invalid_signal} = JidokaLink.handle(context([]), %{signal | id: nil})
    assert {:error, :invalid_signal} = JidokaLink.handle(context([]), %{})
  end

  test "a JSON batch returns independent results in request order" do
    ctx = context([{"agents.create", "research"}, {"agents.get", "research"}])
    create = request("command", "agents.create", %{"id" => "research", "name" => "Research"}, 1)
    denied = request("query", "agents.get", %{"id" => "other"}, 1)
    read = request("query", "agents.get", %{"id" => "research"}, 1)

    items = [
      Codec.to_map(create),
      %{"id" => "missing-fields"},
      Codec.to_map(denied),
      nil,
      Codec.to_map(read)
    ]

    assert {:ok, json} = JidokaLink.handle_json(ctx, JSON.encode!(items))

    assert [
             %{"linkreplyto" => create_id, "data" => %{"status" => "ok", "result" => agent}},
             %{"status" => "error", "error" => %{"code" => "invalid_signal"}},
             %{"linkreplyto" => denied_id, "data" => %{"error" => %{"code" => "forbidden"}}},
             %{"status" => "error", "error" => %{"code" => "invalid_signal"}},
             %{"linkreplyto" => read_id, "data" => %{"status" => "ok", "result" => same_agent}}
           ] = JSON.decode!(json)

    assert [create_id, denied_id, read_id] == [create.id, denied.id, read.id]
    assert %{"id" => "research"} = agent
    assert same_agent == agent
  end

  test "a duplicate Signal field fails only that batch item" do
    signal = request("query", "catalog.search", %{}, 1)
    json = Codec.serialize!(signal)
    duplicate_id = String.replace_prefix(json, "{", ~s({"id":"duplicate",))
    batch = " [#{duplicate_id},#{json}] "

    assert {:ok, reply} = JidokaLink.handle_json(context([]), batch)

    assert [
             %{"error" => %{"code" => "invalid_signal"}},
             %{"linkreplyto" => id, "data" => %{"status" => "ok"}}
           ] = JSON.decode!(reply)

    assert id == signal.id
  end

  test "a reply that exceeds the codec limit does not discard other batch replies" do
    ctx = context([{"agents.get", "research"}])
    search = request("query", "catalog.search", %{}, 1)
    denied = request("query", "agents.get", %{"id" => "other"}, 1)
    batch = Codec.serialize!([search, denied])

    previous = Application.fetch_env(:jido, :max_payload_bytes)

    on_exit(fn ->
      case previous do
        {:ok, limit} -> Application.put_env(:jido, :max_payload_bytes, limit)
        :error -> Application.delete_env(:jido, :max_payload_bytes)
      end
    end)

    Application.put_env(:jido, :max_payload_bytes, byte_size(batch))

    assert {:ok, json} = JidokaLink.handle_json(ctx, batch)

    assert [
             %{"linkreplyto" => search_id, "error" => %{"code" => "reply_encoding_failed"}},
             %{"linkreplyto" => denied_id, "data" => %{"error" => %{"code" => "forbidden"}}}
           ] = JSON.decode!(json)

    assert [search_id, denied_id] == [search.id, denied.id]
    assert {:error, :invalid_signal} = JidokaLink.handle_json(ctx, batch <> " ")
  end

  test "a JSON batch accepts 100 Signals and rejects invalid frames before dispatch" do
    assert 100 = limit = JidokaLink.max_batch_size()
    ctx = context([{"agents.create", "research"}, {"agents.get", "research"}])
    create = request("command", "agents.create", %{"id" => "research", "name" => "Research"}, 1)
    read = request("query", "agents.get", %{"id" => "research"}, 1)

    assert {:error, :invalid_signal} = JidokaLink.handle_json(ctx, "[]")

    assert {:error, :invalid_signal} =
             JidokaLink.handle_json(ctx, "[#{Codec.serialize!(create)},]")

    too_many = Codec.serialize!([create | List.duplicate(read, limit)])
    assert {:error, :invalid_signal} = JidokaLink.handle_json(ctx, too_many)
    assert {:error, %{"code" => "agent_not_found"}} = JidokaLink.agents(ctx, {:get, "research"})

    batch = Codec.serialize!([create | List.duplicate(read, limit - 1)])
    assert {:ok, json} = JidokaLink.handle_json(ctx, batch)
    assert {:ok, replies} = Codec.deserialize(json)
    assert length(replies) == limit
    assert Enum.all?(replies, &match?(%{"status" => "ok"}, &1.data))
  end

  test "an external caller cannot dispatch a local operation" do
    operation = "onboarding.finish"
    data = %{"operation" => operation, "args" => [nil, "Forged", "openai:gpt-5-mini"]}

    request =
      Signal.new!("jidoka.link.local.request", data,
        source: "/jidoka/link/local",
        dataschema: "urn:jidoka:link:local:1"
      )

    assert {:ok, decoded} = request |> Codec.serialize!() |> Codec.deserialize()

    assert {:ok,
            %Signal{data: %{"status" => "error", "error" => %{"code" => "unknown_operation"}}}} =
             JidokaLink.handle(context([{operation, "Forged"}]), decoded)

    assert {:error, :invalid_context} =
             JidokaLink.handle({:in_process, Process.whereis(:init)}, decoded)

    assert {:ok, %{completed?: false, agent_id: nil}} = JidokaLink.onboarding({:status, nil})
  end

  defp context(grants), do: %{principal: {:agent, "link-client"}, grants: MapSet.new(grants)}

  defp success(ctx, kind, id, input) do
    assert %{"status" => "ok", "result" => result} = call(ctx, kind, id, input)
    result
  end

  defp error_code(%{"status" => "error", "error" => %{"code" => code}}), do: code

  defp call(ctx, kind, id, input, version \\ 1) do
    signal = request(kind, id, input, version)
    assert {:ok, decoded} = signal |> Codec.serialize!() |> Codec.deserialize()
    assert {:ok, reply} = JidokaLink.handle(ctx, decoded)

    assert {:ok, %Signal{type: "jidoka.link.reply"} = reply} =
             reply |> Codec.serialize!() |> Codec.deserialize()

    assert reply.id != signal.id
    assert reply.extensions["linkreplyto"] == signal.id
    reply.data
  end

  defp request(kind, id, input, version) do
    Signal.new!("jidoka.link.#{kind}.#{id}", input,
      source: "urn:jidoka:instance:claimed-owner",
      dataschema: "urn:jidoka:link:#{id}:#{version}"
    )
  end
end
