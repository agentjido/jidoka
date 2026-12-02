defmodule Jidoka.AgentDraftTest do
  use JidokaWeb.ConnCase, async: false

  @moduletag authenticated: false
  @model "openai:gpt-5-mini"

  setup do
    {:ok, owner} = register_incomplete_user()

    assert {:ok, _setup} =
             Jidoka.finish_onboarding(owner, "Operator", @model, probe: fn _ -> :ok end)

    assert {:ok, %{id: room}} = JidokaLink.chat({:open_agent_dm, owner, "operator"})
    %{owner: owner, room: room}
  end

  test "approval saves exactly one reviewed revision and can be repeated", %{
    owner: owner,
    room: room
  } do
    assert {:ok, draft} = Jidoka.propose_agent_draft(room, fields())
    assert {:error, :agent_not_found} = Jidoka.get_agent_definition("release-reviewer")

    assert {:ok, edited} =
             Jidoka.edit_agent_draft(owner, room, draft.id, 1, fields("Review upgrades."))

    assert {:error, :draft_conflict} = Jidoka.approve_agent_draft(owner, room, draft.id, 1)

    assert {:error, :forbidden} =
             Jidoka.approve_agent_draft(%{owner | id: "wrong"}, room, draft.id, 2)

    assert {:error, :forbidden} = Jidoka.approve_agent_draft(owner, "other-room", draft.id, 2)

    assert {:ok, %{definition_version: 1} = saved} =
             Jidoka.approve_agent_draft(owner, room, draft.id, 2)

    assert saved.document == edited.document
    assert {:ok, ^saved} = Jidoka.approve_agent_draft(owner, room, draft.id, 2)
    assert {:ok, [^saved]} = Jidoka.agent_definition_history(saved.id)
  end

  test "an existing Agent leaves another draft open", %{owner: owner, room: room} do
    assert {:ok, draft} = Jidoka.propose_agent_draft(room, fields())
    assert {:ok, _agent} = Jidoka.create_chat_agent(fields())
    assert {:error, :agent_already_exists} = Jidoka.approve_agent_draft(owner, room, draft.id, 1)
    assert {:ok, [%{approved: false, version: 1}]} = Jidoka.list_agent_drafts(owner, room)
  end

  test "Operator proposals save schedules only after owner approval", %{owner: owner, room: room} do
    schedule = %{"id" => "review", "cron" => "0 14 * * *", "prompt" => "Review open items."}
    input = Map.merge(fields(), %{"room_id" => room, "schedules" => [schedule]})
    agent = input["id"]

    assert {:ok, %{"draft_id" => draft}} =
             JidokaLink.operator_call(room, "agents.propose_chat", input)

    assert {:error, :agent_not_found} = Jidoka.get_agent_definition(agent)

    assert {:ok, _edited} =
             Jidoka.edit_agent_draft(
               owner,
               room,
               draft,
               1,
               fields("Review release notes each day.")
             )

    assert {:ok, %{document: %{"schedules" => [^schedule]}}} =
             Jidoka.approve_agent_draft(owner, room, draft, 2)

    assert {:ok, rows} = Jidoka.agent_schedules(owner)
    assert [%{enabled?: false}] = Enum.filter(rows, &(&1.agent_id == agent))

    assert {:ok, %{"draft_id" => removal}} =
             JidokaLink.operator_call(room, "agents.propose_chat_revision", %{
               "room_id" => room,
               "id" => agent,
               "expected_stream_version" => 1,
               "fields" => %{"schedules" => []}
             })

    assert {:ok, %{document: %{"schedules" => [^schedule]}}} = Jidoka.get_agent_definition(agent)

    assert {:ok, %{document: %{"schedules" => []}}} =
             Jidoka.approve_agent_draft(owner, room, removal, 1)
  end

  test "resolves names and requires a new approval after a competing Agent revision", %{
    owner: owner,
    room: room
  } do
    assert {:ok, original} = Jidoka.create_chat_agent(fields())
    agent = original.id
    assert {:ok, _} = Jidoka.create_chat_agent(Map.put(fields(), "id", "another-reviewer"))

    assert {:ok, %{"choices" => [%{"id" => "another-reviewer"}, %{"id" => ^agent}]}} =
             JidokaLink.operator_call(room, "agents.inspect_chat", %{
               "room_id" => room,
               "query" => "release reviewer"
             })

    assert {:ok, %{"agent" => %{"id" => ^agent, "saved_revision" => 1, "live_revision" => nil}}} =
             JidokaLink.operator_call(room, "agents.inspect_chat", %{
               "room_id" => room,
               "query" => agent
             })

    assert {:ok, proposal} =
             Jidoka.propose_operator_revision(room, agent, 1, %{"prompt" => "Check owners."})

    assert proposal.proposal["changes"]["prompt"] == %{
             "before" => "Review release notes.",
             "after" => "Check owners."
           }

    assert {:ok, ^original} = Jidoka.get_agent_definition(agent)

    assert {:ok, other} =
             Jidoka.revise_agent_fields(owner, agent, 1, %{"name" => "New display name"})

    assert {:error, {:agent_stream_conflict, 2}} =
             Jidoka.approve_agent_draft(owner, room, proposal.id, 1)

    assert {:ok, [%{approved: false, version: 1}]} = Jidoka.list_agent_drafts(owner, room)

    assert {:ok, %{version: 2, proposal: %{"base" => 2}}} =
             Jidoka.rebase_operator_revision(owner, room, proposal.id, 1)

    assert {:error, :draft_conflict} = Jidoka.approve_agent_draft(owner, room, proposal.id, 1)

    assert {:ok, %{definition_version: 3} = saved} =
             Jidoka.approve_agent_draft(owner, room, proposal.id, 2)

    assert saved.document["name"] == other.document["name"]
    assert {:ok, ^saved} = Jidoka.approve_agent_draft(owner, room, proposal.id, 2)
    assert {:ok, [^original, ^other, ^saved]} = Jidoka.agent_definition_history(agent)

    assert {:error, %{"code" => "forbidden"}} =
             JidokaLink.operator_call(nil, "agents.inspect_chat", %{
               "room_id" => room,
               "query" => agent
             })
  end

  test "saves Agent fields against the revision opened by the owner", %{owner: owner} do
    assert {:ok, original} = Jidoka.create_chat_agent(fields())
    id = original.id
    changes = %{"name" => "Release Notes Reviewer", "prompt" => "Check release notes."}

    assert {:ok, %{fields: %{"model" => @model}, stream_version: 1}} =
             JidokaLink.agents({:editor, owner, id})

    assert {:error, :forbidden} =
             Jidoka.revise_agent_fields(%{owner | id: "wrong"}, id, 1, changes)

    assert {:error, :reserved_agent} = Jidoka.revise_agent_fields(owner, "operator", 1, changes)

    assert {:error, %{issues: [%{path: ["name"]}]}} =
             Jidoka.revise_agent_fields(owner, id, 1, %{"name" => ""})

    assert {:ok, ^original} = Jidoka.revise_agent_fields(owner, id, 1, %{})

    assert {:ok, %{definition_version: 2} = saved} =
             JidokaLink.agents({:revise_fields, owner, id, 1, changes})

    assert {:ok, ^saved} = Jidoka.revise_agent_fields(owner, id, 1, changes)

    assert {:error, {:agent_stream_conflict, 2}} =
             Jidoka.revise_agent_fields(owner, id, 1, %{"name" => "Stale name"})

    assert {:ok,
            %{
              fields: %{
                "name" => "Release Notes Reviewer",
                "model" => @model,
                "prompt" => "Check release notes."
              }
            }} = Jidoka.agent_editor(owner, id)

    custom = JidokaTest.DefinitionFixtures.document("custom", "Custom")
    assert {:ok, _} = Jidoka.create_agent(custom)

    assert {:ok, %{document: %{"definition" => definition}}} =
             Jidoka.revise_agent_fields(owner, "custom", 1, %{"description" => "Custom agent"})

    assert definition == custom["definition"]

    assert {:error, %{issues: [_]}} =
             Jidoka.revise_agent_fields(owner, "custom", 2, %{"prompt" => "No AI Plugin"})

    assert {:ok, [^original, ^saved]} = Jidoka.agent_definition_history(id)
  end

  defp fields(prompt \\ "Review release notes.") do
    %{"id" => "release-reviewer", "name" => "Release Reviewer", "prompt" => prompt}
  end
end
