defmodule Jidoka.Agents.BuilderTurnTest do
  use Jidoka.StorageCase, async: false

  import Mimic

  alias Jidoka.Realm
  alias JidokaTest.BuilderHost

  setup do
    BuilderHost.start!()
    start_supervised!(Jidoka.Runtime.headless_task_child())
    Mimic.set_mimic_global()
    :ok
  end

  test "The Builder answers from the file its model asked to read" do
    test = self()
    model = BuilderHost.model()

    stub(ReqLLM, :generate_text, fn ^model, context, options ->
      case List.last(ReqLLM.Context.to_list(context)) do
        %{role: :tool, tool_call_id: "read-1"} = result ->
          send(test, {:tool_result, result})
          response(model, context, :stop, ReqLLM.Context.assistant("The note says hello."))

        _request ->
          send(test, {:tools, options[:tools] |> Enum.map(& &1.name) |> Enum.sort()})
          call = ReqLLM.ToolCall.new("read-1", "read", ~s({"path":"note.txt"}))
          response(model, context, :tool_calls, ReqLLM.Context.assistant("", tool_calls: [call]))
      end
    end)

    assert {:ok, builder} =
             Jidoka.create_agent_instance("builder", "turn:1",
               definition_version: 1,
               state: %{workspace: %{realm_id: create_realm!("hello")}}
             )

    assert {:ok, %{"status" => "completed", "output" => "The note says hello."}} =
             Jidoka.run(builder.agent_id, "What does note.txt say?")

    assert_received {:tools, ["bash", "edit", "glob", "grep", "read", "run_check", "write"]}
    assert_received {:tool_result, result}
    assert result |> inspect(limit: :infinity, structs: false) =~ "hello"
  end

  test "a model call does not repeat a read that a later read replaced" do
    test = self()
    model = BuilderHost.model()
    calls = :counters.new(1, [])

    stub(ReqLLM, :generate_text, fn ^model, context, _options ->
      :counters.add(calls, 1, 1)
      n = :counters.get(calls, 1)

      tools =
        for %{role: :tool, metadata: %{tool_output: output}} <- ReqLLM.Context.to_list(context),
            do: output

      send(test, {:seen, n, tools})

      if n <= 2 do
        call = ReqLLM.ToolCall.new("read-#{n}", "read", ~s({"path":"note.txt"}))
        response(model, context, :tool_calls, ReqLLM.Context.assistant("", tool_calls: [call]))
      else
        response(model, context, :stop, ReqLLM.Context.assistant("Done."))
      end
    end)

    assert {:ok, builder} =
             Jidoka.create_agent_instance("builder", "turn:2",
               definition_version: 1,
               state: %{workspace: %{realm_id: create_realm!("hello")}}
             )

    assert {:ok, %{"output" => "Done."}} = Jidoka.run(builder.agent_id, "Read note.txt twice.")

    assert_received {:seen, 2, [%{"content" => "hello"}]}
    assert_received {:seen, 3, [%{"omitted" => _, "path" => "note.txt"}, %{"content" => "hello"}]}
  end

  defp response(model, context, reason, message) do
    {:ok,
     %ReqLLM.Response{
       id: Jido.Id.uuid7(),
       model: model,
       context: context,
       finish_reason: reason,
       message: message
     }}
  end

  defp create_realm!(content) do
    id = "realm-#{Ecto.UUID.generate()}"
    root = Path.expand(Path.join([Application.fetch_env!(:jidoka, :data_root), "realms", id]))
    on_exit(fn -> File.rm_rf!(root) end)

    assert {:ok, _} = Jidoka.create_realm(id)
    assert {:ok, handle} = Realm.open(id)
    assert :ok = Realm.write(handle, "/note.txt", content)
    assert :ok = Realm.close(handle)
    id
  end
end
