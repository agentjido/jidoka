defmodule Jidoka.PublicApiUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.{Accounts, Agents, Chat, Inference, Runtime}
  alias Jidoka.Accounts.User

  @moduletag :unit
  @owner_id "owner"
  @owner %User{id: @owner_id, node_owner: true}
  @caller {:human, @owner_id}
  @room "operator-room"
  @agent "reviewer"
  @fields %{"model" => "openai:gpt-5-mini", "prompt" => "Review each change."}

  test "requires the persisted owner before calling Agent tests, schedules, and editing" do
    expect(Accounts, :owner, fn ->
      send(self(), :checked_owner)
      {:ok, %User{id: "different-owner", node_owner: true}}
    end)

    assert {:error, :forbidden} = Jidoka.start_agent_test(%{id: @owner_id}, @agent, %{})
    assert {:error, :forbidden} = Jidoka.get_agent_test(%User{id: @owner_id}, @agent, "run")
    assert {:error, :forbidden} = Jidoka.agent_schedules(nil)

    refute_received :checked_owner
    reject(Agents, :editor, 1)
    assert {:error, :forbidden} = Jidoka.agent_editor(@owner, @agent)
    assert_received :checked_owner
  end

  test "carries the verified owner and exact request across the runtime boundary" do
    owner()
    request = %{id: "run", revision: 4, input: "Check the release."}
    run = %{id: "run", revision: 4, status: :queued}

    expect(Runtime, :start_test, fn @owner_id, @agent, ^request -> {:ok, run} end)
    assert {:ok, ^run} = Jidoka.start_agent_test(@owner, @agent, request)

    expect(Runtime, :get_test, fn @owner_id, @agent, "run" -> {:ok, run} end)
    assert {:ok, ^run} = Jidoka.get_agent_test(@owner, @agent, "run")

    expect(Runtime, :agent_schedules, fn @owner_id -> {:ok, [%{id: "daily"}]} end)
    assert {:ok, [%{id: "daily"}]} = Jidoka.agent_schedules(@owner)

    expect(Runtime, :set_agent_schedule, fn @owner_id, @agent, "daily", false, 6 ->
      {:error, {:revision_conflict, 7}}
    end)

    assert {:error, {:revision_conflict, 7}} =
             Jidoka.set_agent_schedule(@owner, @agent, "daily", false, 6)
  end

  test "returns the saved and active revision separately and carries a field edit version" do
    owner()
    editor = %{revision: 6, fields: @fields}
    stub(Agents, :editor, fn @agent -> {:ok, editor} end)

    expect(Runtime, :agent_status, fn @agent ->
      {:ok, %{residency: :active, definition_version: 5}}
    end)

    assert {:ok, %{revision: 6, live_revision: 5}} = Jidoka.agent_editor(@owner, @agent)

    expect(Runtime, :agent_status, fn @agent ->
      {:ok, %{residency: :inactive, definition_version: 6}}
    end)

    assert {:ok, %{revision: 6, live_revision: nil}} = Jidoka.agent_editor(@owner, @agent)

    expect(Agents, :revise_fields, fn @agent, 6, @fields -> {:ok, %{revision: 7}} end)
    assert {:ok, %{revision: 7}} = Jidoka.revise_agent_fields(@owner, @agent, 6, @fields)
  end

  test "validates both revisions when an owner corrects a tested Agent" do
    owner()
    saved = %{"id" => @agent, "name" => "Review"}
    edited = Map.put(saved, "instructions", @fields)
    stub(Agents, :get, fn @agent -> {:ok, %{document: saved, definition_version: 4}} end)
    expect(Agents, :test_profile, 3, fn ^saved -> {:ok, %{model: @fields["model"]}} end)

    assert {:ok, %{revision: 4}} = Jidoka.agent_test_profile(@owner, @agent)

    assert {:error, {:agent_stream_conflict, 4}} =
             Jidoka.revise_agent_test_profile(@owner, @agent, 3, @fields)

    assert {:error, :invalid_input} =
             Jidoka.revise_agent_test_profile(@owner, @agent, 4, %{"model" => "only a model"})

    expect(Agents, :preview, fn {:edit, @agent, @fields} -> {:ok, %{document: edited}} end)
    expect(Agents, :test_profile, fn ^edited -> {:ok, %{model: @fields["model"]}} end)
    expect(Agents, :revise, fn @agent, ^edited, [expected_stream_version: 4] -> {:ok, edited} end)
    assert {:ok, ^edited} = Jidoka.revise_agent_test_profile(@owner, @agent, 4, @fields)
  end

  test "lists model availability only for authoring queries that can return models" do
    models = [%{id: "openai:gpt-5-mini"}]
    expect(Inference, :available_models, 2, fn -> models end)

    for {params, expected_models} <- [
          {%{}, models},
          {%{"kind" => "model"}, models},
          {%{"kind" => "action"}, []}
        ] do
      expect(Agents, :authoring_options, fn ^params, ^expected_models -> {:ok, %{items: []}} end)
      assert {:ok, %{items: []}} = Jidoka.agent_authoring_options(params)
    end
  end

  test "opens Chat only for a saved Agent and keeps the caller and retry key intact" do
    expect(Agents, :get, fn @agent -> {:error, :agent_not_found} end)
    assert {:error, :agent_not_found} = Jidoka.open_agent_chat(@caller, @agent)

    stub(Agents, :get, fn @agent -> {:ok, %{definition_version: 4}} end)
    room = %{id: "agent-room"}

    expect(Chat, :open_dm, fn @caller, [@caller, {:agent, @agent}], %{} -> {:ok, room} end)
    assert {:ok, ^room} = Jidoka.open_agent_chat(@caller, @agent)

    expect(Chat, :start_conversation, fn @caller, @agent, "retry" -> {:ok, room} end)
    assert {:ok, ^room} = Jidoka.start_chat_conversation(@caller, @agent, "retry")
  end

  test "scope-checks Operator drafts and dispatches exact test and edit inputs" do
    owner()

    expect(Chat, :get_room, fn @caller, @room ->
      {:ok, %{kind: :group, owner: @caller, agents: [%{agent_id: "operator"}]}}
    end)

    assert {:error, :forbidden} = Jidoka.start_operator_test(@owner, @room, @agent, %{id: "run"})
    refute Jidoka.operator_owner_room?(nil)

    operator_room()
    assert Jidoka.operator_owner_room?(@room)

    expect(Agents, :propose_chat, fn @owner_id, @room, @fields -> {:ok, :proposed} end)
    assert {:ok, :proposed} = Jidoka.propose_agent_draft(@room, @fields)

    expect(Agents, :list_chat_drafts, fn @owner_id, @room -> {:ok, [:draft]} end)
    assert {:ok, [:draft]} = Jidoka.list_agent_drafts(@owner, @room)

    expect(Agents, :edit_chat_draft, fn @owner_id, @room, "draft", 5, @fields ->
      {:ok, :edited}
    end)

    assert {:ok, :edited} = Jidoka.edit_agent_draft(@owner, @room, "draft", 5, @fields)

    expect(Agents, :rebase_chat_revision, fn @owner_id, @room, "draft", 6 -> {:ok, :rebased} end)
    assert {:ok, :rebased} = Jidoka.rebase_operator_revision(@owner, @room, "draft", 6)

    expect(Agents, :approve_chat_draft, fn @owner_id, @room, "draft", 7 -> {:ok, :approved} end)
    assert {:ok, :approved} = Jidoka.approve_agent_draft(@owner, @room, "draft", 7)

    expect(Runtime, :start_test, fn @owner_id, @agent, %{id: "run", room_id: @room} ->
      {:ok, :queued}
    end)

    assert {:ok, :queued} = Jidoka.start_operator_test(@owner, @room, @agent, %{id: "run"})
  end

  test "reuses only a failed test for the same Agent in the current Operator Chat" do
    operator_room()

    expect(Runtime, :get_chat_test, fn @owner_id, @room, "run" ->
      {:ok, %{agent_id: "someone-else", status: :failed}}
    end)

    assert {:error, :test_run_not_retryable} =
             Jidoka.propose_operator_revision(@room, @agent, 3, @fields, "run")

    expect(Runtime, :get_chat_test, fn @owner_id, @room, "run" ->
      {:ok, %{agent_id: @agent, status: :failed}}
    end)

    expect(Agents, :propose_chat_revision, fn @owner_id, @room, @agent, 3, @fields, "run" ->
      {:ok, :revision_draft}
    end)

    assert {:ok, :revision_draft} =
             Jidoka.propose_operator_revision(@room, @agent, 3, @fields, "run")
  end

  test "uses the saved revision for an Operator test and restricts result reads to that room" do
    operator_room()
    expect(Agents, :get, fn @agent -> {:ok, %{definition_version: 5}} end)

    expect(Runtime, :start_test, fn @owner_id, @agent, request ->
      assert request.revision == 5
      assert request.room_id == @room
      assert request.input == "Review"
      assert request.expectation == "Ready"
      assert {:ok, _id} = Ecto.UUID.cast(request.id)
      {:ok, :queued}
    end)

    assert {:ok, :queued} = Jidoka.run_operator_test(@room, @agent, "Review", "Ready")

    expect(Runtime, :get_chat_test, 2, fn @owner_id, @room, "run" -> {:ok, :result} end)
    assert {:ok, :result} = Jidoka.get_operator_test(@owner, @room, "run")
    assert {:ok, :result} = Jidoka.operator_test_results(@room, "run")

    expect(Runtime, :list_chat_tests, fn @owner_id, @room, "page-token" -> {:ok, [:older]} end)
    expect(Runtime, :list_chat_tests, fn @owner_id, @room, nil -> {:ok, [:recent]} end)
    assert {:ok, [:older]} = Jidoka.list_operator_tests(@owner, @room, "page-token")
    assert {:ok, [:recent]} = Jidoka.operator_test_results(@room)
  end

  test "uses the private room message to select the corresponding saved Lua call trace" do
    expect(Chat, :operator_reply_session, fn @owner, @room, "message" ->
      {:ok, {"session", "turn"}}
    end)

    expect(Runtime, :lua_calls, fn "session", "turn" -> {:ok, [%{operation: "inspect"}]} end)
    assert {:ok, [%{operation: "inspect"}]} = Jidoka.operator_lua_calls(@owner, @room, "message")

    expect(Chat, :operator_reply_session, fn @owner, @room, "gone" -> {:error, :not_found} end)
    assert {:error, :not_found} = Jidoka.operator_lua_calls(@owner, @room, "gone")
  end

  test "shows only available scheduled messages and bounds their displayed text" do
    operator_room()

    rows = [
      %{room_id: "schedule", agent_id: @agent, last_turn_id: "turn"},
      %{room_id: "expired", agent_id: @agent, last_turn_id: "missing"},
      %{room_id: "unused", agent_id: @agent, last_turn_id: nil}
    ]

    expect(Runtime, :agent_schedules, fn @owner_id -> {:ok, rows} end)

    expect(Chat, :get_turn, fn @caller, "schedule", @agent, "turn" ->
      {:ok, %{message_id: "root", reply: %{id: "reply"}}}
    end)

    expect(Chat, :get_turn, fn @caller, "expired", @agent, "missing" -> {:error, :not_found} end)

    timestamp = ~U[2026-12-04 17:00:00Z]

    expect(Chat, :read_history, fn @caller, "schedule", {:message_view, "root"} ->
      {:ok, %{author: %{id: "scheduler"}, timestamp: timestamp, text: String.duplicate("a", 301)}}
    end)

    expect(Chat, :read_history, fn @caller, "schedule", {:message_view, "reply"} ->
      {:error, :not_found}
    end)

    assert {:ok, [%{recent: [message]}, %{recent: []}, %{recent: []}]} =
             Jidoka.operator_schedules(@room)

    assert message == %{
             "author" => "scheduler",
             "at" => to_string(timestamp),
             "text" => String.duplicate("a", 300)
           }
  end

  test "inspects saved Agent details only in the private Operator room" do
    owner()

    expect(Chat, :get_room, fn @caller, @room -> {:error, :not_found} end)
    assert {:error, :forbidden} = Jidoka.inspect_operator_agent(@room, "Review")

    operator_room()
    expect(Agents, :resolve_chat_agent, fn "Unknown" -> {:ok, %{matches: []}} end)

    expect(Agents, :resolve_chat_agent, fn "Review" ->
      {:ok, %{agent: %{id: @agent, revision: 4}}}
    end)

    expect(Runtime, :agent_status, fn @agent ->
      {:ok, %{residency: :active, definition_version: 3}}
    end)

    assert {:ok, %{matches: []}} = Jidoka.inspect_operator_agent(@room, "Unknown")

    assert {:ok, %{agent: %{id: @agent, revision: 4, live_revision: 3}}} =
             Jidoka.inspect_operator_agent(@room, "Review")

    expect(Agents, :propose_chat_revision, fn @owner_id, @room, @agent, 4, @fields, nil ->
      {:ok, :revision_draft}
    end)

    assert {:ok, :revision_draft} = Jidoka.propose_operator_revision(@room, @agent, 4, @fields)
  end

  test "scopes Operator session and trace queries to the built-in identity" do
    expect(Chat, :recent_agent_sessions, fn "operator" -> {:ok, [%{id: "run"}]} end)
    expect(Runtime, :session_trace, fn "operator", "run" -> {:ok, [%{event: :completed}]} end)

    assert {:ok, [%{id: "run"}]} = Jidoka.recent_operator_sessions()
    assert {:ok, [%{event: :completed}]} = Jidoka.operator_session_trace("run")
  end

  defp owner, do: stub(Accounts, :owner, fn -> {:ok, @owner} end)

  defp operator_room do
    owner()

    stub(Chat, :get_room, fn @caller, @room ->
      {:ok, %{kind: :dm, owner: @caller, agents: [%{agent_id: "operator"}]}}
    end)
  end
end
