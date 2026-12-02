defmodule Jidoka.AgentSchedulesTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.{Chat, Runtime, Settings}
  alias Jidoka.Runtime.{ChatReplies, Schedules}

  @agent "scheduled-agent"
  @model "openai:gpt-4o-mini"
  @schedule %{
    "id" => "review",
    "cron" => "*/5 * * * *",
    "prompt" => "Check for items that need attention."
  }

  test "a due Operator prompt wakes the Agent and saves one Turn in its scheduled Chat" do
    owner = create_test_owner!()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "", @model, probe: fn @model -> :ok end)

    assert {:error, :forbidden} = Jidoka.agent_schedules(%{id: owner.id})

    assert {:error, :forbidden} =
             Jidoka.set_agent_schedule(nil, "operator", "status-check", true, 1)

    assert {:ok, [%{enabled?: false}]} = Jidoka.agent_schedules(owner)
    assert :ok = Jidoka.set_agent_schedule(owner, "operator", "status-check", true, 1)

    assert %{room_id: room, next_due: due} = schedule(owner)
    now = DateTime.to_unix(due)

    assert {:ok, %{definition_version: 2}} = Jidoka.configure_operator_model(@model, :medium)
    assert %{enabled?: true, next_due: ^due} = schedule(owner)
    assert :ok = Schedules.run_due(now - 1, now - 2)
    assert {:ok, nil} = Chat.reply_work(:next)

    Mimic.set_mimic_global()

    Mimic.expect(ReqLLM, :stream_text, fn model, context, _opts ->
      message = ReqLLM.Context.assistant("No work needs attention.")
      JidokaTest.InferenceStream.reply(model, context, :stop, message)
    end)

    start_supervised!(Jidoka.Jido)
    assert {:ok, %{residency: :inactive}} = Runtime.agent_status("operator")

    assert :ok = Schedules.run_due(now, now - 1)
    assert :ok = Schedules.run_due(now, now - 1)
    assert {:ok, %{id: turn}} = Chat.reply_work(:next)

    assert {:ok, [%{actor: %{kind: :system, id: "scheduler"}}]} =
             Jidoka.list_chat_messages(owner, room)

    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert :idle = ChatReplies.process_next()

    assert {:ok, %{status: :completed}} = Jidoka.get_chat_turn(owner, room, "operator", turn)

    assert {:error, :room_not_found} =
             Jidoka.get_chat_turn({:human, "someone-else"}, room, "operator", turn)

    assert {:ok, %{events: events}} = JidokaAdmin.Traces.turn(turn)
    assert Enum.any?(events, &(&1.stage == :scheduled_prompt))

    assert {:ok, [%{actor: %{kind: :system}}, %{actor: %{kind: :agent, id: "operator"}}]} =
             Jidoka.list_chat_messages(owner, room)

    assert {:ok, _message} = Jidoka.post_chat_message(owner, room, "Unrelated manual message")

    assert {:ok,
            [
              %{
                last_turn_id: ^turn,
                recent: [
                  %{"author" => "scheduler", "text" => "Check the Jidoka system" <> _},
                  %{"author" => "operator", "text" => "No work needs attention."}
                ]
              }
            ]} = Jidoka.operator_schedules(room)
  end

  test "recovers an interrupted handoff with the same Turn and skips offline and busy slots" do
    owner = create_test_owner!()
    create_scheduled_agent!()
    assert :ok = Jidoka.set_agent_schedule(owner, @agent, "review", true, 1)

    assert %{room_id: room, next_due: due} = schedule(owner)
    now = DateTime.to_unix(due)

    assert :ok = Schedules.run_due(now, now + 1)
    assert {:ok, nil} = Chat.reply_work(:next)
    assert %{next_due: due} = schedule(owner)
    now = DateTime.to_unix(due)

    Mimic.stub(Settings, :put_for_user, fn user, key, value, opts ->
      Mimic.call_original(Settings, :put_for_user, [user, key, value, opts])
    end)

    Mimic.expect(Settings, :put_for_user, 2, fn user, key, value, opts ->
      if value[@agent <> "/review"]["pending"] do
        Mimic.call_original(Settings, :put_for_user, [user, key, value, opts])
      else
        {:error, :settings_storage_error}
      end
    end)

    assert :ok = Schedules.run_due(now, now - 1)
    assert {:ok, %{id: turn}} = Chat.reply_work(:next)
    assert %{next_due: ^due} = schedule(owner)

    assert :ok = Schedules.run_due(now + 2, now + 2)
    assert {:ok, %{id: ^turn}} = Chat.reply_work(:next)

    assert %{next_due: next, last_turn_id: ^turn} = schedule(owner)
    assert DateTime.diff(next, due) == 300
    assert :ok = Schedules.run_due(now + 300, now + 2)
    assert {:ok, [%{actor: %{kind: :system}}]} = Jidoka.list_chat_messages(owner, room)

    assert :ok = Jidoka.set_agent_schedule(owner, @agent, "review", false, 1)
    assert %{enabled?: false, next_due: nil, last_turn_id: ^turn} = schedule(owner)
    assert {:ok, %{id: ^turn}} = Chat.reply_work(:next)
  end

  test "validates schedules and requires the owner to enable a changed declaration" do
    owner = create_test_owner!()
    %{document: document} = create_scheduled_agent!()

    for schedules <- [[@schedule, @schedule], [%{@schedule | "cron" => "invalid"}]] do
      assert {:error, %{issues: [%{path: ["schedules"], code: :invalid_schedules}]}} =
               Jidoka.revise_agent(@agent, Map.put(document, "schedules", schedules),
                 expected_stream_version: 1
               )
    end

    assert :ok = Jidoka.set_agent_schedule(owner, @agent, "review", true, 1)
    assert %{next_due: due} = schedule(owner)
    changed = Map.put(document, "schedules", [%{@schedule | "prompt" => "Review all queues."}])
    assert {:ok, _revision} = Jidoka.revise_agent(@agent, changed, expected_stream_version: 1)
    assert %{enabled?: false, schedule: %{"prompt" => "Review all queues."}} = schedule(owner)

    assert {:error, :schedule_changed} =
             Jidoka.set_agent_schedule(owner, @agent, "review", true, 1)

    now = DateTime.to_unix(due)
    assert :ok = Schedules.run_due(now, now - 1)
    assert {:ok, nil} = Chat.reply_work(:next)
    assert :ok = Jidoka.set_agent_schedule(owner, @agent, "review", true, 2)
    assert %{enabled?: true} = schedule(owner)
  end

  defp create_scheduled_agent! do
    document =
      JidokaTest.DefinitionFixtures.document(@agent, "Scheduled Agent", %{
        "id" => "fixture/ai-session",
        "vsn" => 1
      })
      |> Map.put("schedules", [@schedule])

    assert {:ok, revision} = Jidoka.create_agent(document)
    revision
  end

  defp schedule(owner) do
    assert {:ok, [schedule]} = Jidoka.agent_schedules(owner)
    schedule
  end
end
