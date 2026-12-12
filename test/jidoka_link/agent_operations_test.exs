defmodule JidokaLinkTest.AgentOperationsTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  alias Jido.Signal
  alias JidokaTest.Integration.LinkClient

  import JidokaLinkTest.Helpers

  @moduletag :unit
  @agent "research"
  @room "room_operator"
  @document %{"id" => @agent, "name" => "Research"}
  @definition %{
    id: @agent,
    document: @document,
    definition_version: 2,
    stream_version: 3,
    restored_from_definition_version: 1,
    created_at: ~U[2026-12-03 12:15:00Z]
  }

  setup :verify_on_exit!

  test "local run pages omit private results and preserve the cursor" do
    row = %{
      id: "saved",
      agent_id: @agent,
      turn_id: "turn",
      status: "completed",
      updated_at: 123,
      output: "private"
    }

    Mimic.expect(Jidoka, :list_headless_sessions, fn @agent, [limit: 1] ->
      {:ok, %{sessions: [row], next: "cursor"}}
    end)

    Mimic.expect(Jidoka, :subscribe_agent_runs, fn @agent -> :ok end)
    assert :ok = JidokaLink.agents({:subscribe_runs, @agent})

    assert {:ok, %{runs: [run], next: "cursor"}} =
             JidokaLink.agents({:list_runs, @agent, limit: 1})

    assert run == %{
             session_id: "saved",
             agent_id: @agent,
             turn_id: "turn",
             status: "completed",
             updated_at: 123
           }
  end

  test "creates a blank revision from a preview and maps backend definition errors to public errors" do
    context = context(~w(agents.get agents.create agents.revise))

    Mimic.expect(Jidoka, :preview_agent_definition, fn {:new, @document} ->
      {:ok, %{document: @document}}
    end)

    Mimic.expect(Jidoka, :create_agent, fn @document -> {:ok, @definition} end)
    Mimic.expect(Jidoka, :get_agent_definition, fn @agent -> {:ok, @definition} end)

    assert {:ok,
            %{
              "id" => @agent,
              "document" => @document,
              "definition_version" => 2,
              "stream_version" => 3,
              "restored_from_definition_version" => 1,
              "created_at" => "2026-12-03T12:15:00Z"
            } = saved} = JidokaLink.agents(context, {:create_blank, @agent, "Research"})

    assert {:ok, ^saved} = JidokaLink.agents(context, {:get, @agent})

    issue = %{code: :not_supported, path: ["model"], message: "Select a known model"}

    Mimic.expect(Jidoka, :revise_agent, fn @agent, @document, [expected_stream_version: 3] ->
      {:error, %{code: :invalid_agent_definition, issues: [issue]}}
    end)

    assert {:error,
            %{
              "code" => "invalid_agent_definition",
              "issues" => [
                %{
                  "code" => "not_supported",
                  "path" => ["model"],
                  "message" => "Select a known model"
                }
              ]
            }} = JidokaLink.agents(context, {:revise, @agent, @document, 3})

    for {reason, error} <- [
          {{:agent_stream_conflict, 4},
           %{"code" => "agent_stream_conflict", "current_stream_version" => 4}},
          {:no_revision_changes, %{"code" => "no_revision_changes"}},
          {:private_backend_failure, %{"code" => "operation_failed"}}
        ] do
      Mimic.expect(Jidoka, :revise_agent, fn @agent, @document, [expected_stream_version: 3] ->
        {:error, reason}
      end)

      assert {:error, ^error} = JidokaLink.agents(context, {:revise, @agent, @document, 3})
    end
  end

  test "keeps chat authoring, activation, and Runtime status separate" do
    ctx = context(~w(agents.create_chat agents.activate agents.status))
    input = Map.put(@document, "prompt", "Find sources")

    Mimic.expect(Jidoka, :create_chat_agent, fn ^input -> {:ok, @definition} end)

    assert %{"status" => "ok", "result" => %{"id" => @agent, "definition_version" => 2}} =
             signal(ctx, "command", "agents.create_chat", input)

    Mimic.expect(Jidoka, :create_chat_agent, fn ^input -> {:error, :invalid_model} end)

    assert %{"error" => %{"code" => "invalid_model"}} =
             signal(ctx, "command", "agents.create_chat", input)

    activate = %{"id" => @agent, "definition_version" => 2}

    Mimic.expect(Jidoka, :activate_agent, fn @agent, [definition_version: 2] ->
      {:ok,
       %{residency: :active, definition_version: 2, saved_definition_version: 3, pid: self()}}
    end)

    assert %{
             "result" => %{
               "id" => @agent,
               "residency" => "active",
               "definition_version" => 2,
               "saved_definition_version" => 3
             }
           } =
             signal(ctx, "command", "agents.activate", activate)

    operator = %{ctx | grants: MapSet.new([{"agents.activate", "operator"}])}

    assert %{"error" => %{"code" => "reserved_agent"}} =
             signal(operator, "command", "agents.activate", %{activate | "id" => "operator"})

    for {reason, code} <- [
          {:runtime_status_unavailable, "runtime_status_unavailable"},
          {:backend_offline, "operation_failed"}
        ] do
      Mimic.expect(Jidoka, :agent_runtime_status, fn @agent -> {:error, reason} end)

      assert %{"error" => %{"code" => ^code}} =
               signal(ctx, "query", "agents.status", %{"id" => @agent})
    end
  end

  test "offers drafts and reviewed revisions only in the owner's Operator room" do
    assert {:error, :unknown_operation} = JidokaLink.operator_call(@room, "agents.missing", %{})
    Mimic.stub(Jidoka, :operator_owner_room?, fn room -> room == @room end)

    fields = Map.merge(@document, %{"room_id" => @room, "prompt" => "Find sources"})
    draft = %{id: "draft-1", document: @document, proposal: %{"base" => %{"version" => 3}}}

    Mimic.expect(Jidoka, :propose_agent_draft, fn @room, ^fields -> {:ok, draft} end)

    assert {:ok, %{"draft_id" => "draft-1", "id" => @agent}} =
             JidokaLink.operator_call(@room, "agents.propose_chat", fields)

    assert {:error, %{"code" => "forbidden"}} =
             JidokaLink.operator_call("other-room", "agents.propose_chat", fields)

    ctx = %{
      principal: {:agent, "operator"},
      grants: MapSet.new([{"agents.propose_chat", @room}, {"agents.inspect_chat", @room}])
    }

    assert %{"error" => %{"code" => "forbidden"}} =
             signal(ctx, "command", "agents.propose_chat", fields)

    assert %{"error" => %{"code" => "forbidden"}} =
             signal(ctx, "query", "agents.inspect_chat", %{
               "room_id" => @room,
               "query" => "research"
             })

    revisions = %{
      "room_id" => @room,
      "id" => @agent,
      "expected_stream_version" => 3,
      "fields" => %{"prompt" => "Revised"}
    }

    Mimic.expect(Jidoka, :propose_operator_revision, fn @room,
                                                        @agent,
                                                        3,
                                                        %{"prompt" => "Revised"},
                                                        nil ->
      {:ok, draft}
    end)

    assert {:ok, %{"draft_id" => "draft-1", "id" => @agent, "base" => %{"version" => 3}}} =
             JidokaLink.operator_call(@room, "agents.propose_chat_revision", revisions)

    Mimic.expect(Jidoka, :propose_agent_draft, fn @room, ^fields ->
      {:error, :agent_already_exists}
    end)

    assert {:error, %{"code" => "agent_already_exists"}} =
             JidokaLink.operator_call(@room, "agents.propose_chat", fields)
  end

  test "filters Operator schedules and summarizes isolated test results without exposing backend fields" do
    Mimic.stub(Jidoka, :operator_owner_room?, fn @room -> true end)
    run_id = "00000000-0000-0000-0000-000000000001"
    output = String.duplicate("x", 1510)

    run = %{
      id: run_id,
      agent_id: @agent,
      status: :completed,
      stage: :reply,
      output: output,
      internal_token: "hidden"
    }

    for {field, result} <- [
          {"choices", %{choices: [%{id: @agent}]}},
          {"agent", %{agent: %{id: @agent}}}
        ] do
      Mimic.expect(Jidoka, :inspect_operator_agent, fn @room, "Research" -> {:ok, result} end)

      assert {:ok, %{^field => mapped}} =
               operator("agents.inspect_chat", %{"query" => "Research"})

      assert mapped == if(field == "choices", do: [%{"id" => @agent}], else: %{"id" => @agent})
    end

    rows =
      for id <- [@agent, "other"],
          do: %{
            agent_id: id,
            schedule: %{
              "id" => "daily",
              "cron" => "0 0 * * *",
              "prompt" => String.duplicate("x", 202)
            },
            enabled?: true,
            next_due: ~U[2026-12-04 00:00:00Z],
            failure: nil,
            recent: []
          }

    Mimic.expect(Jidoka, :operator_schedules, fn @room -> {:ok, rows} end)

    assert {:ok,
            %{
              "schedules" => [
                %{
                  "agent_id" => @agent,
                  "schedule_id" => "daily",
                  "prompt" => prompt,
                  "next_due" => "2026-12-04T00:00:00Z"
                }
              ]
            }} =
             operator("agents.chat_schedules", %{"id" => @agent})

    assert String.length(prompt) == 200

    Mimic.expect(Jidoka, :run_operator_test, fn @room, @agent, "hello", "world" -> {:ok, run} end)

    assert {:ok,
            %{"test" => %{"id" => ^run_id, "status" => "completed", "stage" => "reply"} = summary}} =
             operator("agents.run_chat_test", %{
               "id" => @agent,
               "input" => "hello",
               "expected" => "world"
             })

    refute Map.has_key?(summary, "output")
    refute Map.has_key?(summary, "internal_token")

    Mimic.expect(Jidoka, :operator_test_results, fn @room, nil ->
      {:ok, %{tests: List.duplicate(run, 6)}}
    end)

    assert {:ok, %{"tests" => [^summary, ^summary, ^summary, ^summary, ^summary]}} =
             operator("agents.chat_tests", %{})

    Mimic.expect(Jidoka, :operator_test_results, fn @room, ^run_id -> {:ok, run} end)

    assert {:ok, %{"test" => %{"id" => ^run_id, "output" => preview} = details}} =
             operator("agents.chat_tests", %{"run_id" => run_id})

    assert String.length(preview) == 1500
    refute Map.has_key?(details, "internal_token")
  end

  test "Operator inventory lists only public action fields and masks storage errors" do
    Mimic.expect(Jidoka, :actions, fn ->
      [%{"id" => "echo", "vsn" => 1, "label" => "Echo", "source" => "internal"}]
    end)

    assert {:ok,
            %{"items" => [%{"id" => "echo", "vsn" => 1, "label" => "Echo"}], "next_offset" => nil}} =
             JidokaLink.operator_inventory("actions", 0)

    Mimic.expect(Jidoka, :list_agent_definitions, fn -> {:error, :private_backend_error} end)

    assert {:error, %{"code" => "inventory_unavailable"}} =
             JidokaLink.operator_inventory("agents", 0)

    Mimic.expect(Jidoka, :list_agent_definitions, fn -> {:ok, [@definition]} end)

    assert {:ok,
            %{"items" => [%{"id" => @agent, "name" => "Research", "definition_version" => 2}]}} =
             JidokaLink.operator_inventory("agents", 0)
  end

  test "Operator reads only rooms it belongs to and cannot use configured Agent write grants" do
    put_test_env(:jidoka, :link_clients, [
      %{
        "id" => "operator",
        "grants" => %{
          "agents.create" => [@agent],
          "agents.get" => [@agent],
          "invalid" => [nil, ""],
          "wrong" => "not-a-list"
        }
      }
    ])

    Mimic.expect(Jidoka, :get_chat_room, 2, fn {:agent, "operator"}, "room_other" ->
      {:ok,
       %{
         id: "room_other",
         owner: {:human, "owner"},
         title: "Other",
         kind: :group,
         status: :active,
         agents: [],
         participants: []
       }}
    end)

    Mimic.expect(Jidoka, :get_chat_room, fn {:agent, "operator"}, "hidden" ->
      {:error, :room_not_found}
    end)

    assert {:ok, %{"room_id" => "room_other"}} =
             JidokaLink.operator_call(@room, "chat.rooms.get", %{"room_id" => "room_other"})

    assert {:error, %{"code" => "forbidden"}} =
             JidokaLink.operator_call(@room, "chat.rooms.get", %{"room_id" => "hidden"})

    Mimic.reject(Jidoka, :preview_agent_definition, 1)

    assert {:error, %{"code" => "forbidden"}} =
             JidokaLink.operator_call(@room, "agents.create", @document)

    Mimic.expect(Jidoka, :get_agent_definition, fn @agent -> {:ok, @definition} end)

    assert {:ok, %{"id" => @agent}} =
             JidokaLink.operator_call(@room, "agents.get", %{"id" => @agent})
  end

  defp signal(context, kind, operation, data) do
    assert {:ok, %Signal{data: result}} =
             JidokaLink.handle(context, LinkClient.signal(kind, operation, data))

    result
  end

  defp context(operations),
    do: %{principal: {:agent, "link-client"}, grants: MapSet.new(operations, &{&1, @agent})}

  defp operator(operation, data),
    do: JidokaLink.operator_call(@room, operation, Map.put(data, "room_id", @room))
end
