defmodule Jidoka.RuntimeTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  @runtime Jidoka.Runtime.Supervisor

  setup do
    Mimic.set_mimic_global()
    register_counter_schema()
    start_supervised!(@runtime)
    :ok
  end

  setup :verify_on_exit!

  test "binds the saved revision and applies a newer revision explicitly" do
    id = "runtime-revisions"
    assert {:ok, saved} = save_agent(id)
    assert {:error, :agent_instance_not_found} = Jidoka.get_agent_instance(id)

    assert {:ok, %{definition_version: 1, residency: :active}} =
             Jidoka.activate_agent(id, definition_version: 1)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent(id, %{saved.document | "name" => "Revised"},
               expected_stream_version: 1
             )

    assert {:ok, %{definition_version: 1}} = Jidoka.get_agent_instance(id)

    assert {:error, :instance_revision_conflict} =
             Jidoka.activate_agent(id, definition_version: 2)

    assert :ok = Jidoka.hibernate_agent(id)
    assert {:ok, %{definition_version: 1, residency: :passivated}} = Jidoka.get_agent_instance(id)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.apply_agent_revision(id, 2, expected_definition_version: 1)

    assert :ok = stop_supervised(@runtime)
    start_supervised!(@runtime)
    assert {:ok, %{definition_version: 2}} = Jidoka.activate_agent(id)
  end

  test "recovers an applied checkpoint before promoting the binding and preserves state" do
    id = "runtime-revision-recovery"
    assert {:ok, saved} = save_agent(id)
    assert {:ok, %{id: first}} = Jidoka.put_inbox_signal(id, signal("before", 3))
    assert %{result: %{"reply" => %{"data" => %{"count" => 3}}}} = eventually_completed(first)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.revise_agent(id, %{saved.document | "name" => "Revised"},
               expected_stream_version: 1
             )

    assert {:error, :instance_revision_conflict} =
             until_ready(fn ->
               Jidoka.apply_agent_revision(id, 2, expected_definition_version: 3)
             end)

    replacement = barrier(:checkpoint_replaced)

    stub(Jido, :replace_agent, fn instance, address, definition, opts ->
      result = Mimic.call_original(Jido, :replace_agent, [instance, address, definition, opts])
      if match?({:ok, _}, result), do: replacement.()
      result
    end)

    test_pid = self()

    start_supervised!(
      {Task,
       fn ->
         result =
           until_ready(fn ->
             Jidoka.apply_agent_revision(id, 2, expected_definition_version: 1)
           end)

         send(test_pid, {:apply_result, result})
       end}
    )

    assert_receive {:checkpoint_replaced, lost_owner}, 5_000

    assert {:ok, %{definition_version: 1, target_definition_version: 2}} =
             Jidoka.get_agent_instance(id)

    assert {:error, :agent_revision_change_pending} =
             Jidoka.put_inbox_signal(id, signal("blocked", 1))

    stop_at_barrier(lost_owner)
    assert_receive {:apply_result, {:error, :agent_runtime_unavailable}}

    assert {:ok, %{definition_version: 2}} = until_ready(fn -> Jidoka.activate_agent(id) end)
    assert {:ok, %{id: next}} = Jidoka.put_inbox_signal(id, signal("after", 2))
    assert %{result: %{"reply" => %{"data" => %{"count" => 5}}}} = eventually_completed(next)
  end

  test "buffers ordered Signals with repeatable receipts and restores delivery" do
    id = "runtime-inbox"
    assert {:ok, _} = save_agent(id)
    assert {:ok, %{status: :paused}} = Jidoka.pause_inbox(id)

    signal = signal("signal-1", 5)

    assert {:ok, %{id: first, state: :queued, duplicate?: false}} =
             Jidoka.put_inbox_signal(id, signal)

    assert {:ok, %{id: ^first, duplicate?: true}} = Jidoka.put_inbox_signal(id, signal)

    assert {:error, :idempotency_conflict} =
             Jidoka.put_inbox_signal(id, %{signal | data: %{"value" => 6}})

    assert {:ok, %{id: second, state: :queued}} =
             Jidoka.put_inbox_signal(id, signal("signal-2", 8))

    assert {:ok, [%{id: ^second}, %{id: ^first}]} = Jidoka.list_inbox_items(id, state: :queued)

    assert :ok = stop_supervised(@runtime)
    start_supervised!(@runtime)
    assert {:ok, %{state: :queued}} = Jidoka.get_inbox_item(first)
    assert {:ok, %{status: :active}} = Jidoka.resume_inbox(id)

    assert %{result: %{"reply" => %{"data" => %{"count" => 5}}}} = eventually_completed(first)
    assert %{result: %{"reply" => %{"data" => %{"count" => 13}}}} = eventually_completed(second)
    assert {:ok, %{id: ^first, state: :completed}} = Jidoka.put_inbox_signal(id, signal)
    assert {:error, :inbox_item_not_retryable} = Jidoka.retry_inbox_item(first)
  end

  test "fences a lost submitter before retrying its intent" do
    id = "runtime-lost-submitter"
    assert {:ok, _} = save_agent(id)
    assert {:ok, %{status: :paused}} = Jidoka.pause_inbox(id)
    assert {:ok, %{id: first}} = Jidoka.put_inbox_signal(id, signal("first", 3))
    assert {:ok, %{id: next}} = Jidoka.put_inbox_signal(id, signal("next", 2))

    barrier = barrier(:before_submit)

    stub(Jido.AgentServer, :submit, fn worker, signal, opts ->
      if opts[:turn_id] == first, do: barrier.()
      Mimic.call_original(Jido.AgentServer, :submit, [worker, signal, opts])
    end)

    assert {:ok, _} = Jidoka.resume_inbox(id)
    assert_receive {:before_submit, lost_owner}, 5_000
    assert {:ok, %{state: :running, attempt_count: 1}} = Jidoka.get_inbox_item(first)
    assert {:ok, %{state: :queued}} = Jidoka.get_inbox_item(next)
    stop_at_barrier(lost_owner)

    assert %{attempt_count: 2, result: %{"reply" => %{"data" => %{"count" => 3}}}} =
             eventually_completed(first)

    assert %{result: %{"reply" => %{"data" => %{"count" => 5}}}} = eventually_completed(next)
  end

  test "recovers a retained Turn after its delivery owner exits" do
    id = "runtime-retained-turn"
    assert {:ok, _} = save_agent(id)
    assert {:ok, %{status: :paused}} = Jidoka.pause_inbox(id)
    assert {:ok, %{id: first}} = Jidoka.put_inbox_signal(id, signal("first", 3))
    assert {:ok, %{id: next}} = Jidoka.put_inbox_signal(id, signal("next", 2))

    barrier = barrier(:result_retained)

    stub(Jido, :turn_result, fn instance, address, turn_id ->
      result = Mimic.call_original(Jido, :turn_result, [instance, address, turn_id])
      if turn_id == first and match?({:ok, %{status: :committed}}, result), do: barrier.()
      result
    end)

    assert {:ok, _} = Jidoka.resume_inbox(id)
    assert_receive {:result_retained, lost_owner}, 5_000
    assert {:ok, %{state: :running, attempt_count: 1}} = Jidoka.get_inbox_item(first)
    assert {:ok, %{state: :queued}} = Jidoka.get_inbox_item(next)
    stop_at_barrier(lost_owner)

    assert %{attempt_count: 1, result: %{"reply" => %{"data" => %{"count" => 3}}}} =
             eventually_completed(first)

    assert %{result: %{"reply" => %{"data" => %{"count" => 5}}}} = eventually_completed(next)
  end

  test "continues caller-owned Sessions in Inbox order and keeps them across restart" do
    id = "runtime-sessions"
    assert {:ok, _} = save_ai_agent(id)

    expect(ReqLLM, :generate_text, 3, &model_response/3)

    assert {:ok, %{id: session}} = Jidoka.create_session(id, %{title: "Ticket"})
    assert {:ok, %{id: other}} = Jidoka.create_session(id)
    assert {:ok, _} = Jidoka.pause_inbox(id)
    assert {:ok, %{id: first}} = Jidoka.send_message(session, "First", idempotency_key: "first")

    assert {:ok, %{id: second}} =
             Jidoka.send_message(session, "Second", idempotency_key: "second")

    assert {:ok, %{id: separate}} = Jidoka.send_message(other, "Other", idempotency_key: "other")
    assert {:error, :session_busy} = Jidoka.close_session(session)
    assert {:ok, _} = Jidoka.resume_inbox(id)

    assert %{result: %{"status" => "committed"}} = eventually_completed(first)
    assert %{result: %{"status" => "committed"}} = eventually_completed(second)
    assert %{result: %{"status" => "committed"}} = eventually_completed(separate)

    assert :ok = stop_supervised(@runtime)
    start_supervised!(@runtime)
    assert {:ok, %{messages: messages}} = Jidoka.get_session(session)
    assert message_texts(messages) == ["First", "User messages: 1", "Second", "User messages: 2"]
    assert {:ok, %{messages: separate_messages}} = Jidoka.get_session(other)
    assert message_texts(separate_messages) == ["Other", "User messages: 1"]

    assert {:ok, [%{revision: other_revision}, %{revision: session_revision}]} =
             Jidoka.list_session_summaries(id)

    assert session_revision > other_revision

    assert {:ok, %{status: :closed}} = Jidoka.close_session(session)

    assert {:ok, %{id: ^first, duplicate?: true}} =
             Jidoka.send_message(session, "First", idempotency_key: "first")

    assert {:error, :session_closed} =
             Jidoka.send_message(session, "Third", idempotency_key: "third")
  end

  test "rolls back Session publication with the receipt and resumes acknowledgement" do
    id = "runtime-session-recovery"
    assert {:ok, _} = save_ai_agent(id)
    expect(ReqLLM, :generate_text, 1, &model_response/3)
    assert {:ok, %{id: session}} = Jidoka.create_session(id)
    assert {:ok, _} = Jidoka.pause_inbox(id)
    assert {:ok, %{id: item}} = Jidoka.send_message(session, "First", idempotency_key: "first")

    test_pid = self()
    abort_once = :atomics.new(1, [])

    stub(Ash, :update, fn record, attrs, opts ->
      if is_struct(record, Jidoka.Runtime.Ingress.Item) and record.id == item and
           attrs[:ack_pending] == true and :atomics.compare_exchange(abort_once, 1, 0, 1) == :ok do
        send(test_pid, :publication_rejected)
        {:error, :test_write_failed}
      else
        Mimic.call_original(Ash, :update, [record, attrs, opts])
      end
    end)

    before_ack = barrier(:before_ack)
    after_ack = barrier(:after_ack)

    stub(Jido, :acknowledge_turn_result, fn instance, address, turn_id ->
      if turn_id == item, do: before_ack.()
      result = Mimic.call_original(Jido, :acknowledge_turn_result, [instance, address, turn_id])
      if turn_id == item and result == :ok, do: after_ack.()
      result
    end)

    assert {:ok, _} = Jidoka.resume_inbox(id)
    assert_receive :publication_rejected, 5_000
    assert {:ok, %{messages: [], revision: 0}} = Jidoka.get_session(session)
    assert {:ok, %{result: nil}} = Jidoka.get_inbox_item(item)

    assert_receive {:before_ack, first_owner}, 8_000
    assert {:ok, %{state: :completed, attempt_count: 1}} = Jidoka.get_inbox_item(item)
    assert {:ok, %{messages: messages, revision: revision}} = Jidoka.get_session(session)
    assert message_texts(messages) == ["First", "User messages: 1"]
    stop_at_barrier(first_owner)

    assert_receive {:after_ack, second_owner}, 5_000
    stop_at_barrier(second_owner)

    assert {:ok, %{id: next}} = Jidoka.put_inbox_signal(id, signal("after-ack", 1))
    assert {:ok, %{state: :failed}} = eventually(next, :failed)
    assert {:ok, %{messages: ^messages, revision: ^revision}} = Jidoka.get_session(session)
  end

  defp save_agent(id) do
    route = %{
      "path" => "test.work",
      "handler" => %{
        "kind" => "action",
        "target" => %{"id" => "fixture/runtime-counter", "vsn" => 1}
      },
      "as" => nil,
      "defaults" => %{"$type" => "map", "entries" => []},
      "reply" => %{"type" => "test.work.result", "from" => %{"source" => "output", "path" => []}},
      "state" => %{"source" => "output", "path" => []}
    }

    id
    |> JidokaTest.DefinitionFixtures.document("Runtime Test")
    |> put_in(["definition", "definition", "schema"], %{
      "id" => "fixture/runtime-counter-state",
      "vsn" => 1
    })
    |> put_in(["definition", "definition", "routes"], [route])
    |> Jidoka.create_agent()
  end

  defp register_counter_schema do
    catalog = Jidoka.Agents.Catalog.open()
    schema = Jido.Joi.object(%{count: Jido.Joi.integer() |> Jido.Joi.default(0)})
    entries = Jido.Catalog.list(catalog.registry)

    fixture =
      Jido.Catalog.Manifest.new!(__MODULE__, :jidoka, [
        %{id: "fixture/runtime-counter-state", vsn: 1, target: schema}
      ])

    registry = Jido.Catalog.new!([fixture | entries])
    stub(Jidoka.Agents.Catalog, :open, fn -> %{catalog | registry: registry} end)
  end

  defp save_ai_agent(id) do
    {:ok, preview} =
      Jidoka.preview_agent_definition(
        {:new,
         %{
           "id" => id,
           "model" => "openai:gpt-5-mini",
           "plugins" => [
             %{
               "ref" => %{"id" => "jido.ai/agent", "vsn" => 1},
               "config" => %{
                 "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
                 "config" => %{},
                 "tools" => []
               }
             }
           ]
         }}
      )

    Jidoka.create_agent(preview.document)
  end

  defp signal(id, value) do
    Jido.Signal.new!("test.work", %{"value" => value}, id: id, source: "/fixture")
  end

  defp eventually_completed(id) do
    {:ok, receipt} = eventually(id, :completed)
    receipt
  end

  defp eventually(id, state) do
    until = System.monotonic_time(:millisecond) + 8_000
    await_receipt(id, state, until)
  end

  defp await_receipt(id, state, until) do
    case Jidoka.get_inbox_item(id) do
      {:ok, %{state: ^state}} = result ->
        result

      result ->
        if System.monotonic_time(:millisecond) >= until do
          flunk("Expected Inbox state #{state}, got #{inspect(result)}")
        end

        receive do
        after
          20 -> await_receipt(id, state, until)
        end
    end
  end

  defp message_texts(messages) do
    Enum.map(messages, &Jidoka.Runtime.Sessions.visible_text(&1.payload))
  end

  defp barrier(event) do
    latch = :atomics.new(1, [])
    test_pid = self()

    fn ->
      if :atomics.compare_exchange(latch, 1, 0, 1) == :ok do
        send(test_pid, {event, self()})

        receive do
          :release_barrier -> :ok
        end
      end
    end
  end

  defp stop_at_barrier(pid) do
    ref = Process.monitor(pid)
    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}
  end

  defp until_ready(operation, attempts \\ 100)

  defp until_ready(operation, attempts) when attempts > 0 do
    case operation.() do
      {:error, :agent_busy} ->
        receive do
        after
          20 -> until_ready(operation, attempts - 1)
        end

      result ->
        result
    end
  end

  defp until_ready(_operation, 0), do: {:error, :agent_busy}

  defp model_response(model, context, _options) do
    count = Enum.count(context.messages, &(&1.role == :user))

    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: :stop,
       message: ReqLLM.Context.assistant("User messages: #{count}")
     }}
  end
end
