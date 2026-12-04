Code.require_file("link_helper.exs", __DIR__)

defmodule JidokaLinkTest.ContractTest do
  use Jidoka.StorageCase, async: false

  import JidokaLinkTest.Helpers, only: [json_result: 4]

  alias Jido.Signal.Codec
  alias JidokaTest.Integration.LinkClient

  @operations ~w(agents.create agents.get agents.revise)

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

    assert error_code(json_result(context([]), "command", "agents.create_chat", create)) ==
             "forbidden"

    assert error_code(json_result(runtime, "command", "agents.create_chat", create)) ==
             "forbidden"

    assert error_code(json_result(author, "command", "agents.activate", activation)) ==
             "forbidden"

    assert error_code(json_result(author, "query", "agents.status", query)) == "forbidden"
    assert error_code(json_result(runtime, "query", "agents.status", query)) == "agent_not_found"

    assert %{"id" => ^id, "definition_version" => 1} =
             saved = success(author, "command", "agents.create_chat", create)

    assert saved == success(author, "command", "agents.create_chat", create)

    assert error_code(
             json_result(author, "command", "agents.create_chat", %{create | "name" => "Other"})
           ) ==
             "agent_already_exists"

    assert %{"residency" => "inactive", "saved_definition_version" => 1} =
             success(runtime, "query", "agents.status", query)

    assert error_code(
             json_result(runtime, "command", "agents.activate", %{
               activation
               | "definition_version" => 2
             })
           ) ==
             "agent_definition_version_not_found"

    assert %{"residency" => "active", "definition_version" => 1} =
             started = success(runtime, "command", "agents.activate", activation)

    assert started == success(runtime, "command", "agents.activate", activation)

    assert %{"residency" => "active", "definition_version" => 1, "saved_definition_version" => 1} =
             success(runtime, "query", "agents.status", query)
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

    assert error_code(json_result(ctx, "query", "system.inventory", %{input | "offset" => -1})) ==
             "invalid_input"
  end

  test "Agent operations use the same data and access checks through the facade and Signals" do
    ctx = context(for id <- @operations, do: {id, "research"})

    writer = context([{"agents.create", "research"}])
    reader = context([{"agents.get", "research"}])
    input = %{"id" => "research", "name" => "Research"}

    assert error_code(json_result(reader, "command", "agents.create", input)) == "forbidden"

    assert error_code(json_result(writer, "command", "agents.create", %{input | "id" => "other"})) ==
             "forbidden"

    assert error_code(
             json_result(writer, "command", "agents.create", Map.put(input, "grants", []))
           ) ==
             "invalid_input"

    assert error_code(json_result(reader, "query", "agents.get", %{"id" => "research"})) ==
             "agent_not_found"

    assert %{"stream_version" => 1, "document" => original} =
             created = success(writer, "command", "agents.create", input)

    assert created == success(reader, "query", "agents.get", %{"id" => "research"})
    assert {:ok, ^created} = JidokaLink.agents(ctx, {:get, "research"})

    document = Map.put(original, "name", "Research desk")
    request = {:revise, "research", document, 1}
    input = %{"id" => "research", "document" => document, "expected_stream_version" => 1}
    other_agent = context([{"agents.revise", "other"}])

    assert {:error, %{"code" => "forbidden"} = denied} = JidokaLink.agents(other_agent, request)

    assert %{"status" => "error", "error" => ^denied} =
             json_result(other_agent, "command", "agents.revise", input)

    assert {:error, %{"code" => "invalid_input"} = invalid} =
             JidokaLink.agents(ctx, {:revise, "research", document, 0})

    assert %{"status" => "error", "error" => ^invalid} =
             json_result(ctx, "command", "agents.revise", %{
               input
               | "expected_stream_version" => 0
             })

    assert %{"stream_version" => 2, "document" => %{"name" => "Research desk"}} =
             revised = success(ctx, "command", "agents.revise", input)

    assert revised == success(ctx, "command", "agents.revise", input)
    assert {:ok, ^revised} = JidokaLink.agents(ctx, request)
    assert revised == success(ctx, "query", "agents.get", %{"id" => "research"})

    stale = {:revise, "research", original, 1}

    assert {:error,
            %{"code" => "agent_stream_conflict", "current_stream_version" => 2} = conflict} =
             JidokaLink.agents(ctx, stale)

    assert %{"status" => "error", "error" => ^conflict} =
             json_result(ctx, "command", "agents.revise", %{input | "document" => original})
  end

  test "a JSON batch returns independent results in request order" do
    ctx = context([{"agents.create", "research"}, {"agents.get", "research"}])

    create =
      LinkClient.signal(
        "command",
        "agents.create",
        %{"id" => "research", "name" => "Research"},
        1
      )

    denied = LinkClient.signal("query", "agents.get", %{"id" => "other"}, 1)
    read = LinkClient.signal("query", "agents.get", %{"id" => "research"}, 1)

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

  defp context(grants), do: %{principal: {:agent, "link-client"}, grants: MapSet.new(grants)}

  defp success(ctx, kind, id, input) do
    assert %{"status" => "ok", "result" => result} = json_result(ctx, kind, id, input)
    result
  end

  defp error_code(%{"status" => "error", "error" => %{"code" => code}}), do: code
end
