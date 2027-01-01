defmodule JidokaLinkTest.RequestTest do
  use ExUnit.Case, async: true

  import JidokaLinkTest.Helpers

  @moduletag :unit

  alias Jido.Signal
  alias Jido.Signal.Codec
  alias JidokaTest.Integration.LinkClient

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

  test "each grant exposes only its operations, with a stream for subscriptions" do
    for grant <- JidokaLink.inspect_grant_operations(), stream <- [nil, self()] do
      ctx = context([{grant, "link-client"}])
      ctx = if stream, do: Map.put(ctx, :event_stream, stream), else: ctx
      %{"items" => items} = success(ctx, "query", "catalog.search", %{})

      ids =
        for item <- items do
          id = item["id"]
          assert item["dataschema"] == "urn:jidoka:link:#{id}:1"
          assert item["type"] == "jidoka.link.#{item["kind"]}.#{id}"
          id
        end

      allowed =
        case grant do
          "chat.post.approved" -> []
          "subscriptions.subscribe" when is_nil(stream) -> []
          "chat.turn" when is_pid(stream) -> [grant, "subscriptions.subscribe"]
          "work.get" when is_pid(stream) -> [grant, "subscriptions.subscribe"]
          _ -> [grant]
        end

      base = if stream, do: ~w(catalog.search subscriptions.unsubscribe), else: ~w(catalog.search)
      assert Enum.sort(ids) == Enum.sort(base ++ allowed)
    end
  end

  test "subscription search includes variant fields and only common requirements" do
    ctx = Map.put(context([{"subscriptions.subscribe", "room"}]), :event_stream, self())

    assert %{"items" => [summary]} =
             success(ctx, "query", "catalog.search", %{"detail" => "summary", "text" => "turn_id"})

    assert summary["id"] == "subscriptions.subscribe"
    assert summary["required"] == ~w(event target)
    assert summary["arguments"] == Map.new(~w(event target room_id turn_id), &{&1, "string"})
  end

  test "inventory requires a grant for the caller" do
    without_grant = %{principal: {:agent, "operator"}, grants: MapSet.new()}
    wrong_target = %{without_grant | grants: MapSet.new([{"system.inventory", "other"}])}
    wrong_operation = %{without_grant | grants: MapSet.new([{"agents.get", "operator"}])}

    for section <- ["agents", "actions"],
        ctx <- [without_grant, wrong_target, wrong_operation] do
      input = %{"section" => section, "offset" => 0}
      assert error_code(json_result(ctx, "query", "system.inventory", input)) == "forbidden"
    end

    assert %{"items" => []} =
             success(without_grant, "query", "catalog.search", %{"text" => "system.inventory"})
  end

  test "dispatch rejects unknown types, unsupported schemas, and invalid input" do
    ctx = context([{"agents.create", "research"}])
    input = %{"id" => "research", "name" => "Research"}

    assert error_code(json_result(ctx, "command", "agents.delete", input)) == "unknown_operation"

    assert error_code(json_result(ctx, "command", "agents.create", input, 2)) ==
             "unknown_operation"

    assert error_code(json_result(ctx, "command", "agents.create", %{"id" => "research"})) ==
             "invalid_input"

    assert error_code(json_result(ctx, "command", "agents.create", %{input | "name" => 3})) ==
             "invalid_input"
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
    signal = LinkClient.signal("query", "catalog.search", %{}, 1)

    assert {:error, :invalid_context} = JidokaLink.handle(%{"principal" => "owner"}, signal)
    assert {:error, :invalid_signal} = JidokaLink.handle(context([]), %{signal | id: nil})
    assert {:error, :invalid_signal} = JidokaLink.handle(context([]), %{})
    assert {:error, :invalid_signal} = JidokaLink.handle_json(context([]), %{})
    assert {:error, :invalid_signal} = JidokaLink.handle_json(context([]), "null")

    assert {:ok, invalid_context} = JidokaLink.handle_json(nil, Codec.serialize!([signal]))
    assert [%{"error" => %{"code" => "invalid_context"}}] = JSON.decode!(invalid_context)
    assert {:error, :invalid_signal} = JidokaLink.handle_json(nil, Codec.serialize!(signal))
    assert {:error, %{"code" => "invalid_input"}} = JidokaLink.agents(context([]), [])
    assert {:error, :invalid_context} = JidokaLink.agents(nil, {:get, "research"})

    assert {:ok, %Signal{data: %{"error" => %{"code" => "unknown_operation"}}}} =
             JidokaLink.handle({:in_process, self()}, signal)
  end

  test "a duplicate Signal field fails only that batch item" do
    signal = LinkClient.signal("query", "catalog.search", %{}, 1)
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
    search = LinkClient.signal("query", "catalog.search", %{}, 1)
    denied = LinkClient.signal("query", "agents.get", %{"id" => "other"}, 1)
    batch = Codec.serialize!([search, denied])

    put_test_env(:jido, :max_payload_bytes, byte_size(batch))

    assert {:ok, json} = JidokaLink.handle_json(ctx, batch)

    assert [
             %{"linkreplyto" => search_id, "error" => %{"code" => "reply_encoding_failed"}},
             %{"linkreplyto" => denied_id, "data" => %{"error" => %{"code" => "forbidden"}}}
           ] = JSON.decode!(json)

    assert [search_id, denied_id] == [search.id, denied.id]
    assert {:error, :invalid_signal} = JidokaLink.handle_json(ctx, batch <> " ")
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
  end

  test "remote callers cannot manage owner accounts, even with a matching operation name" do
    for name <- ~w(connections create_connection rotate_connection revoke_connection) do
      operation = "inference." <> name
      ctx = context([{operation, "link-client"}])
      assert error_code(json_result(ctx, "command", operation, %{})) == "unknown_operation"
      assert %{"items" => []} = success(ctx, "query", "catalog.search", %{"text" => operation})
    end

    assert {:error, :forbidden} = JidokaLink.inference({:connections, nil})
    assert {:error, :forbidden} = JidokaLink.inference({:create_connection, nil, %{}})
    assert {:error, :forbidden} = JidokaLink.inference({:rotate_connection, nil, "id", "key"})
    assert {:error, :forbidden} = JidokaLink.inference({:revoke_connection, nil, "id"})
  end

  test "the local catalog checks operation names and argument counts" do
    assert {:error, %{"code" => "unknown_operation"}} = JidokaLink.agents({:get, "one"})
    assert {:error, %{"code" => "invalid_input"}} = JidokaLink.inference(:scan)
  end

  test "a JSON batch accepts 100 Signals and rejects invalid frames before dispatch" do
    assert 100 = limit = JidokaLink.max_batch_size()
    ctx = context([])
    put_test_env(:jidoka, :link_middleware, [__MODULE__])
    requests = for _index <- 1..limit, do: LinkClient.signal("query", "catalog.search", %{}, 1)

    assert {:error, :invalid_signal} = JidokaLink.handle_json(ctx, "[]")

    assert {:error, :invalid_signal} =
             JidokaLink.handle_json(ctx, "[#{Codec.serialize!(hd(requests))},]")

    assert {:error, :invalid_signal} =
             JidokaLink.handle_json(ctx, Codec.serialize!([hd(requests) | requests]))

    refute_received {:batch_dispatched, _}
    assert {:ok, json} = JidokaLink.handle_json(ctx, Codec.serialize!(requests))
    first_request = hd(requests).id
    assert_received {:batch_dispatched, ^first_request}
    assert {:ok, replies} = Codec.deserialize(json)
    assert Enum.map(replies, & &1.extensions["linkreplyto"]) == Enum.map(requests, & &1.id)
    assert Enum.all?(replies, &match?(%{"status" => "ok"}, &1.data))
  end

  def call(:inbound, signal) do
    send(self(), {:batch_dispatched, signal.id})
    signal
  end

  def call(:outbound, signal), do: signal

  defp context(grants), do: %{principal: {:agent, "link-client"}, grants: MapSet.new(grants)}

  defp success(ctx, kind, id, input) do
    assert %{"status" => "ok", "result" => result} = json_result(ctx, kind, id, input)
    result
  end

  defp error_code(%{"status" => "error", "error" => %{"code" => code}}), do: code
end
