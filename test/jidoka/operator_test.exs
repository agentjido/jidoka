defmodule Jidoka.OperatorTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Catalog.Discovery
  alias Jidoka.Agents.Operator.{RunLua, Workspace}
  alias Jidoka.Realm
  alias JidokaLink, as: Link

  @model "openai:gpt-5-mini"
  @note "The notebook is in drawer nine."

  test "catalog discovery resolves the stable Operator Lua action ID" do
    assert :ok = Discovery.refresh()
    assert %{target: RunLua} = Discovery.get("jidoka/agents/operator/run-inventory-lua", 1)
  end

  test "keeps a note across turns in the Operator direct message" do
    Mimic.set_mimic_global()
    caller = self()

    Mimic.expect(ReqLLM, :stream_text, 6, fn model, context, opts ->
      {:ok, resolved} = ReqLLM.model(model)

      send(
        caller,
        {:model_request, LLMDB.format({resolved.provider, resolved.id}), opts[:reasoning_effort]}
      )

      {reason, message} =
        case List.last(ReqLLM.Context.to_list(context)) do
          %{role: :user, content: parts} ->
            prompt = Enum.map_join(parts, & &1.text)

            {id, script} =
              if String.contains?(prompt, "Where is the notebook?") do
                {"recall_note", ~s|return recall_note("notebook")|}
              else
                {"remember_note", ~s|return remember_note("notebook", "#{@note}")|}
              end

            call = ReqLLM.ToolCall.new(id, "run_lua", Jason.encode!(%{script: script}))
            {:tool_calls, ReqLLM.Context.assistant("", tool_calls: [call])}

          %{role: :tool, tool_call_id: call, metadata: %{tool_output: %{"text" => output}}} ->
            send(caller, {:tool_result, call, JSON.decode!(output)})
            {:stop, ReqLLM.Context.assistant("Done.")}
        end

      JidokaTest.InferenceStream.reply(model, context, reason, message)
    end)

    assert {:ok, owner} = JidokaWeb.ConnCase.register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "", "openai:gpt-4o-mini",
               probe: fn "openai:gpt-4o-mini" -> :ok end
             )

    assert {:ok, %{definition_version: 2}} = Jidoka.configure_operator_model(@model, :medium)

    assert {:ok, %{id: room}} = Link.chat({:open_agent_dm, owner, "operator"})
    assert :ok = Link.chat({:subscribe, owner, room})
    start_chat_runtime!()

    assert {:ok, _message} =
             Link.chat({:post, owner, room, %{text: "Remember where the notebook is."}, "save"})

    assert_receive {:chat_changed, ^room}
    assert_receive {:model_request, @model, "medium"}, 5_000
    assert_receive {:tool_result, "remember_note", %{"saved" => true}}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
    assert {:ok, %{id: "default", profile_id: "local-files"}} = Jidoka.get_realm("default")

    assert {:ok, %{partition: partition}} = Jido.agent_address(Jidoka.Jido, "operator")

    assert {:ok, %{state: %{memory: %{notes: [%{value: %{text: @note}}]}}}, _revision} =
             Jido.Persistence.load_agent_with_revision(
               Jidoka.Jido,
               Jidoka.Agents.Operator,
               "operator",
               instance: Jidoka.Jido,
               partition: partition
             )

    assert {:ok, _message} =
             Link.chat({:post, owner, room, %{text: "Where is the notebook?"}, "recall"})

    assert_receive {:chat_changed, ^room}
    assert_receive {:tool_result, "recall_note", %{"found" => true, "text" => @note}}, 5_000
    assert_receive {:chat_changed, ^room}, 5_000
  end

  test "publishes a limit reply after the Operator uses its Chat tool budget" do
    Mimic.set_mimic_global()
    start_supervised!(Jidoka.Jido)
    calls = start_supervised!({Agent, fn -> 0 end})

    Mimic.expect(ReqLLM, :stream_text, 25, fn model, context, _opts ->
      round = Agent.get_and_update(calls, fn count -> {count + 1, count + 1} end)

      if round == 25 do
        assert %{role: :tool, tool_call_id: "round-24"} =
                 context |> ReqLLM.Context.to_list() |> List.last()
      end

      arguments = Jason.encode!(%{script: "return #{round}"})
      call = ReqLLM.ToolCall.new("round-#{round}", "run_lua", arguments)
      message = ReqLLM.Context.assistant("", tool_calls: [call])
      JidokaTest.InferenceStream.reply(model, context, :tool_calls, message)
    end)

    assert {:ok, owner} = JidokaWeb.ConnCase.register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "", "openai:gpt-4o-mini",
               probe: fn "openai:gpt-4o-mini" -> :ok end
             )

    assert {:ok, %{id: room}} = Link.chat({:open_agent_dm, owner, "operator"})

    assert {:ok, _message} =
             Link.chat(
               {:post, owner, room, %{text: "Run the tool until you reach the limit."}, "limit"}
             )

    assert {:ok, %{id: turn}} = Jidoka.Chat.reply_work(:next)
    assert :processed = Jidoka.Runtime.ChatReplies.process_next()
    assert :processed = Jidoka.Runtime.ChatReplies.process_next()

    assert {:ok, %{status: :completed, reply: %{text: text}}} =
             Jidoka.get_chat_turn(owner, room, "operator", turn)

    assert text =~ "I reached my step limit"
  end

  @tag :tmp_dir
  test "the Operator binding opens the default Realm and observes its access", %{tmp_dir: root} do
    previous = Application.fetch_env!(:jidoka, :data_root)
    Application.put_env(:jidoka, :data_root, root)
    on_exit(fn -> Application.put_env(:jidoka, :data_root, previous) end)

    admission = %Jido.Plugin.Context.Admission{
      plugin: Workspace,
      agent_id: "operator",
      agent_module: Jidoka.Agents.Operator,
      signal: Jido.Signal.new!("jido.ai.request", %{}, source: "/tests/operator"),
      caller_context: %{},
      plugin_state: nil,
      prepared_input: nil,
      state_version: 0
    }

    assert {:ok, {:error, :operator_realm_required}} = Workspace.admit(nil, admission, [])
    assert {:error, :realm_not_found} = Jidoka.get_realm("default")

    definition = Jido.Agent.definition(Jidoka.Agents.Operator)
    %{data: config} = Enum.find(definition.plugins, &(&1.provider == Workspace))

    assert {:ok, [%{name: :default, profile: :files}] = realms} =
             Workspace.prepare(nil, Map.to_list(config))

    admission = %{admission | caller_context: %{jidoka_operator_dm_id: "private-room"}}
    assert {:ok, {:error, :operator_realm_required}} = Workspace.admit(nil, admission, [])

    admission = %{admission | prepared_input: realms}

    assert {:ok, {:ok, _binding} = runtime} = Workspace.admit(nil, admission, [])
    context = %{plugin_inputs: %{Workspace => %{runtime: runtime}}}
    assert {:ok, _file} = Workspace.file(context, :create, "notes.txt", "saved in the Realm")

    assert {:ok, _realm} = Jidoka.update_realm("default", %{"access" => "read_only"})
    assert {:ok, {:ok, _binding} = runtime} = Workspace.admit(nil, admission, [])
    context = %{plugin_inputs: %{Workspace => %{runtime: runtime}}}

    assert {:ok, %{content: "saved in the Realm"}} =
             Workspace.file(context, :read, "notes.txt")

    assert {:error, :permission_denied} =
             Workspace.file(context, :edit, "notes.txt", "denied")

    assert {:ok, %{archived: true}} = Jidoka.archive_realm("default")
    assert {:ok, {:error, :realm_archived}} = Workspace.admit(nil, admission, [])
    assert {:error, :realm_archived} = Realm.default_binding()
  end
end
