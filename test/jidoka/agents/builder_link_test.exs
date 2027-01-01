defmodule Jidoka.Agents.BuilderLinkTest do
  @moduledoc """
  The Builder's work and its reviews through published Link operations.
  """

  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias JidokaTest.{BuilderHost, BuilderScript}
  alias JidokaTest.Integration.LinkClient

  @source "defmodule Answer do\n  def value, do: 41\nend\n"
  @work ~w(work.submit work.get work.cancel work.events)
  @decisions ~w(decisions.list decisions.get decisions.answer)

  setup do
    BuilderHost.start!()
    start_supervised!(Jidoka.Runtime.headless_task_child())
    realm = BuilderHost.create_realm!(%{"lib/answer.ex" => @source})
    owner = create_test_owner!()

    assert {:ok, %{agent_id: agent}} =
             Jidoka.create_agent_instance("builder", "link:#{System.unique_integer([:positive])}",
               definition_version: 1,
               state: %{workspace: %{realm_id: realm}}
             )

    BuilderScript.install(fn message ->
      case BuilderScript.output(message) do
        nil ->
          {:call, "read", %{path: "lib/answer.ex"}}

        %{"revision" => revision, "content" => _content} ->
          {:call, "edit",
           %{path: "lib/answer.ex", revision: revision, old_text: "41", new_text: "42"}}

        result ->
          {:say, "Edit result: " <> inspect(result)}
      end
    end)

    grants =
      Enum.map(@work, &{&1, agent}) ++
        Enum.map(@decisions, &{&1, owner.id}) ++ [{"system.inventory", owner.id}]

    context = %{principal: {:human, owner.id}, grants: MapSet.new(grants)}
    %{context: context, agent: agent, realm: realm, owner: owner}
  end

  test "an owner runs, reviews and approves an edit through Link alone", ctx do
    %{context: context, agent: agent, realm: realm} = ctx
    assert {:ok, events} = JidokaLink.open_events(context)

    assert %{"status" => "ok", "result" => %{"subscription_id" => subscription}} =
             call(events, "command", "subscriptions.subscribe", %{
               "event" => "work.changed",
               "target" => agent
             })

    request = %{"agent_id" => agent, "input" => "Make the answer 42.", "request_id" => "req-1"}

    assert %{
             "status" => "ok",
             "result" => %{"id" => id, "status" => "waiting", "waiting" => true}
           } =
             call(context, "command", "work.submit", request)

    assert {:ok,
            %{"data" => %{"agent_id" => ^agent, "id" => ^id, "subscription_id" => ^subscription}}} =
             LinkClient.receive_event(events)

    # The same request ID returns the same work and does not run it again.
    assert %{"result" => %{"id" => ^id, "status" => "waiting"}} =
             call(context, "command", "work.submit", request)

    assert %{"result" => %{"items" => [listed]}} = call(context, "query", "decisions.list", %{})

    assert %{
             "agent_id" => ^agent,
             "operation_id" => ^id,
             "prompt" => "Approve edit of lib/answer.ex?",
             "choices" => ["approve", "deny"]
           } = listed

    reference = Map.take(listed, ["agent_id", "wait_id", "revision"])

    assert %{
             "result" => %{
               "decision" => ^listed,
               "proposal" => %{
                 "tool" => "edit",
                 "arguments" => %{
                   "path" => "lib/answer.ex",
                   "old_text" => "41",
                   "new_text" => "42"
                 }
               }
             }
           } = call(context, "query", "decisions.get", reference)

    assert BuilderHost.file(realm, "lib/answer.ex") == @source

    assert %{"status" => "error", "error" => %{"code" => "invalid_choice"}} =
             call(context, "command", "decisions.answer", Map.put(reference, "choice", "maybe"))

    assert %{"status" => "error", "error" => %{"code" => "stale_decision"}} =
             call(
               context,
               "command",
               "decisions.answer",
               Map.merge(reference, %{"choice" => "approve", "revision" => "other"})
             )

    assert %{"result" => %{"id" => ^id, "status" => "completed", "waiting" => false}} =
             call(context, "command", "decisions.answer", Map.put(reference, "choice", "approve"))

    assert BuilderHost.file(realm, "lib/answer.ex") =~ "do: 42"
    assert {:ok, %{"data" => %{"id" => ^id}}} = LinkClient.receive_event(events)

    work = %{"agent_id" => agent, "id" => id}

    assert %{"result" => %{"status" => "completed", "result" => %{"output" => output}}} =
             call(context, "query", "work.get", work)

    assert output =~ "replace_text"

    assert %{"result" => %{"items" => items, "next_offset" => nil}} =
             call(context, "query", "work.events", work)

    kinds = Enum.map(items, & &1["kind"])
    assert "ai_review" in kinds
    assert Enum.any?(items, &(&1["name"] == "edit"))
    assert Enum.all?(items, &is_integer(&1["seq"]))

    assert %{"result" => %{"items" => []}} = call(context, "query", "decisions.list", %{})

    assert %{"status" => "error", "error" => %{"code" => "operation_finished"}} =
             call(context, "command", "work.cancel", work)
  end

  test "cancelled work withdraws its decision", %{context: context, agent: agent, realm: realm} do
    assert %{"result" => %{"id" => id, "status" => "waiting"}} =
             call(context, "command", "work.submit", %{"agent_id" => agent, "input" => "Go."})

    assert %{"result" => %{"status" => "failed", "result" => %{"status" => "cancelled"}}} =
             call(context, "command", "work.cancel", %{"agent_id" => agent, "id" => id})

    assert %{"result" => %{"items" => []}} = call(context, "query", "decisions.list", %{})
    assert BuilderHost.file(realm, "lib/answer.ex") == @source
  end

  test "a grant covers one Agent and decisions need the owner", ctx do
    %{context: context, agent: agent, owner: owner} = ctx

    assert %{"result" => %{"id" => id}} =
             call(context, "command", "work.submit", %{"agent_id" => agent, "input" => "Go."})

    # No grant on this Agent.
    other = %{context | grants: MapSet.new(Enum.map(@work, &{&1, "operator"}))}

    for {kind, operation} <- [{"query", "work.get"}, {"command", "work.cancel"}] do
      assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
               call(other, kind, operation, %{"agent_id" => agent, "id" => id})
    end

    # A grant on another Agent does not reach this Agent's work.
    assert %{"status" => "error", "error" => %{"code" => "work_not_found"}} =
             call(other, "query", "work.get", %{"agent_id" => "operator", "id" => id})

    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
             call(other, "query", "decisions.list", %{})

    # Another principal with the grant is still not the owner.
    stranger = %{
      principal: {:peer, "stranger"},
      grants: MapSet.new(Enum.map(@decisions, &{&1, "stranger"}))
    }

    assert %{"result" => %{"items" => []}} = call(stranger, "query", "decisions.list", %{})

    assert %{"result" => %{"items" => [_decision]}} =
             call(context, "query", "decisions.list", %{})

    assert is_binary(owner.id)
  end

  test "the inventory lists Realms", %{context: context, realm: realm} do
    assert %{"result" => %{"items" => items}} =
             call(context, "query", "system.inventory", %{"section" => "realms", "offset" => 0})

    assert %{"id" => ^realm, "archived" => false} = Enum.find(items, &(&1["id"] == realm))
  end

  defp call(context, kind, operation, input) do
    request = LinkClient.signal(kind, operation, input)
    assert {:ok, %Signal{data: data}} = JidokaLink.handle(context, request)
    data
  end
end
