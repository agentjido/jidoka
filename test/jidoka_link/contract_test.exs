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

  test "an external caller cannot dispatch a local operation" do
    data = %{"operation" => "onboarding.start", "args" => ["Forged"]}

    request =
      Signal.new!("jidoka.link.local.request", data,
        source: "/jidoka/link/local",
        dataschema: "urn:jidoka:link:local:1"
      )

    assert {:ok, decoded} = request |> Codec.serialize!() |> Codec.deserialize()

    assert {:ok,
            %Signal{data: %{"status" => "error", "error" => %{"code" => "unknown_operation"}}}} =
             JidokaLink.handle(context([{"onboarding.start", "Forged"}]), decoded)

    assert {:error, :invalid_context} =
             JidokaLink.handle({:in_process, Process.whereis(:init)}, decoded)

    assert {:ok, %{snapshot: %{started_at: nil}}} = JidokaLink.onboarding(:guide)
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
