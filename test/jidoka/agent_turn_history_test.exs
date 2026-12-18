defmodule Jidoka.AgentTurnHistoryTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.{Chat, Runtime, Storage}
  alias Jidoka.Runtime.{ChatReplies, SessionStore}
  alias JidokaTest.Integration.LinkClient
  alias JidokaTest.LinkWebSocketFixture

  @search "chat.turns.search"
  @read "chat.turns.read"
  @term "Éclair verdict"
  @source_script ~s|local hidden = "temporary-input-marker"; return string.rep("x", 1023) .. "#{@term}"|
  @result String.duplicate("x", 1023) <> @term

  @tag :tmp_dir
  test "the Operator and a scoped Link client recover a committed tool result", %{tmp_dir: root} do
    configure_history_file(root)
    assert {:ok, owner} = JidokaWeb.ConnCase.register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "", "openai:gpt-4o-mini",
               probe: fn "openai:gpt-4o-mini" -> :ok end
             )

    assert {:ok, %{id: room}} = Jidoka.open_agent_chat(owner, "operator")

    assert {:ok, %{id: other_room}} =
             Jidoka.create_chat_group(owner, [{:agent, "operator"}], %{title: "Other room"})

    start_supervised!(Jidoka.Jido)
    stub_model()

    first = complete_turn(owner, room, "Capture the finding", "first")
    assert_receive {:tool_result, "capture", @result}, 5_000

    search = %{"room_id" => room, "terms" => @term}
    assert {:ok, %{entries: []}} = Jidoka.search_turn_history(owner, room, search)

    # Simulate a crash after the store commit and before the reply row was acknowledged.
    assert {:ok, entries} = SessionStore.history_entries(first, "Capture the finding")
    assert :ok = Storage.save_turn_history(first, entries)
    reopen_history()
    assert {:ok, 1} = Runtime.index_turn_history()
    assert {:ok, 0} = Runtime.index_turn_history()

    assert {:ok, %{entries: [%{kind: "tool_result", name: "run_lua", sequence: seq} = hit]}} =
             Jidoka.search_turn_history(owner, room, search)

    assert hit.turn_id == first.id
    assert hit.session_id == first.session_id
    assert hit.excerpt =~ @term

    assert {:ok, %{entries: []}} =
             Jidoka.search_turn_history(owner, room, %{"terms" => "temporary-input-marker"})

    assert {:ok, %{entries: [%{name: "user", text: "Capture the finding"}], next_sequence: next}} =
             Jidoka.read_turn_history(owner, room, %{"session_id" => hit.session_id, "limit" => 1})

    assert next == seq

    read = %{
      "room_id" => room,
      "session_id" => hit.session_id,
      "from_sequence" => seq,
      "limit" => 1
    }

    assert {:ok, %{entries: [%{text: prefix, next_text_offset: 1023}]}} =
             Jidoka.read_turn_history(owner, room, read)

    assert {:ok, %{entries: [%{text: @term, next_text_offset: nil}]}} =
             Jidoka.read_turn_history(owner, room, Map.put(read, "text_offset", 1023))

    assert prefix <> @term == @result

    assert {:error, :forbidden} =
             Jidoka.search_turn_history({:agent, "operator"}, room, %{
               "terms" => @term,
               "agent_id" => "some-other-agent"
             })

    assert {:ok, %{entries: []}} = Jidoka.read_turn_history(owner, other_room, read)

    assert {:error, %{"code" => "forbidden"}} =
             JidokaLink.operator_call(other_room, @read, read, %{})

    connection = connect!(owner, %{@search => [room], @read => [room]})

    assert %{"status" => "ok", "result" => %{"entries" => [%{"turn_id" => id}]}} =
             LinkClient.request!(connection, :query, @search, search)

    assert id == first.id

    assert %{"status" => "ok", "result" => %{"entries" => [%{"text" => @term}]}} =
             LinkClient.request!(connection, :query, @read, Map.put(read, "text_offset", 1023))

    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
             LinkClient.request!(connection, :query, @search, %{search | "room_id" => other_room})

    assert :ok = LinkClient.close(connection)

    denied = connect!(owner, %{"chat.history" => [room]})

    assert %{"status" => "error", "error" => %{"code" => "forbidden"}} =
             LinkClient.request!(denied, :query, @search, search)

    assert :ok = LinkClient.close(denied)

    rebuild_history(owner, room, search, id, root)

    complete_turn(owner, room, "Recall the finding", "recall")
    assert_receive {:tool_result, "recall", @term}, 5_000
  end

  defp complete_turn(owner, room, prompt, key) do
    assert {:ok, %{id: trigger_id}} =
             Jidoka.post_chat_message(owner, room, prompt, idempotency_key: key)

    assert {:ok, %{id: id, trigger_id: ^trigger_id}} = Chat.reply_work(:next)
    assert :processed = ChatReplies.process_next()
    assert :processed = ChatReplies.process_next()
    assert {:ok, %{status: :done, failure: nil} = work} = Chat.reply_work({:get, id})
    work
  end

  defp stub_model do
    Mimic.set_mimic_global()
    test = self()

    Mimic.stub(ReqLLM, :stream_text, fn model, context, _options ->
      {reason, message} =
        case List.last(ReqLLM.Context.to_list(context)) do
          %{role: :user, content: parts} ->
            prompt = Enum.map_join(parts, & &1.text)

            {id, script} =
              history_script(prompt)

            call = ReqLLM.ToolCall.new(id, "run_lua", Jason.encode!(%{script: script}))
            {:tool_calls, ReqLLM.Context.assistant("", tool_calls: [call])}

          %{role: :tool, tool_call_id: id, metadata: %{tool_output: %{"text" => text}}} ->
            send(test, {:tool_result, id, text})
            {:stop, ReqLLM.Context.assistant("Done.")}
        end

      JidokaTest.InferenceStream.reply(model, context, reason, message)
    end)
  end

  defp history_script(prompt) do
    if String.contains?(prompt, "Recall the finding"),
      do: {"recall", recap_script()},
      else: {"capture", @source_script}
  end

  defp recap_script do
    """
    local page, err = call("#{@search}", {room_id = current_room, terms = "#{@term}", limit = 1})
    if not page then return err end
    local hit = page.entries[1]
    local full, read_err = call("#{@read}", {
      room_id = current_room, session_id = hit.session_id, from_sequence = hit.sequence,
      text_offset = 1023, limit = 1
    })
    if not full then return read_err end
    return full.entries[1].text
    """
  end

  defp connect!(owner, grants) do
    scope = JidokaLink.authentication({:scope, owner})

    input = %{"label" => "History proof", "transport" => "link", "grants" => grants}
    assert {:ok, credential} = JidokaLink.authentication({:issue_link_credential, scope, input})
    assert {:ok, connection} = LinkClient.connect(LinkWebSocketFixture.start!(credential.token))
    connection
  end

  defp configure_history_file(root) do
    if Storage.target() == :desktop do
      repo = Storage.repo()
      previous = Application.fetch_env!(:jidoka, repo)
      database = Path.join(root, "history-proof.sqlite3")

      options = [
        database: database,
        encryption: [cipher: "aegis256", key: String.duplicate("01", 32)]
      ]

      reopen_history(fn ->
        Application.put_env(:jidoka, repo, Keyword.merge(previous, options))
      end)

      on_exit(fn ->
        [child] = Storage.history_children()
        :ok = Supervisor.terminate_child(Jidoka.Supervisor, child)
        Application.put_env(:jidoka, repo, previous)
        {:ok, _pid} = Supervisor.restart_child(Jidoka.Supervisor, child)
      end)
    end
  end

  defp rebuild_history(owner, room, search, id, root) do
    if Storage.target() == :desktop do
      reopen_history(fn ->
        quarantine_history(root)
      end)

      assert {:ok, %{entries: []}} = Jidoka.search_turn_history(owner, room, search)
      assert {:ok, 1} = Runtime.index_turn_history()

      assert {:ok, %{entries: [%{turn_id: ^id}]}} =
               Jidoka.search_turn_history(owner, room, search)
    end
  end

  defp quarantine_history(root) do
    [file | _sidecars] = files = Storage.turn_history_files(Storage.database_path())
    assert File.regular?(file)
    assert :nomatch = :binary.match(File.read!(file), @term)

    for path <- files, File.exists?(path) do
      File.rename!(path, Path.join(root, Path.basename(path) <> ".quarantine"))
    end
  end

  defp reopen_history(operation \\ fn -> :ok end) do
    if Storage.target() == :desktop do
      [child] = Storage.history_children()
      pid = Process.whereis(child)
      monitor = Process.monitor(pid)
      assert :ok = Supervisor.terminate_child(Jidoka.Supervisor, child)
      assert_receive {:DOWN, ^monitor, :process, ^pid, :shutdown}
      operation.()
      assert {:ok, _pid} = Supervisor.restart_child(Jidoka.Supervisor, child)
    end
  end
end
