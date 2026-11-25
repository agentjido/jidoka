defmodule Jidoka.OnboardingTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Settings
  alias JidokaLink, as: Link

  @operator "operator"
  @model "openai:gpt-5-mini"
  @other_model "openai:gpt-4o-mini"
  @completion "onboarding.completed"

  setup do
    {:ok, owner} = JidokaWeb.ConnCase.register_incomplete_user()
    {:ok, owner: owner}
  end

  test "reports setup access for anonymous, owner, and other callers", %{owner: owner} do
    other_user = %{owner | id: Ash.UUID.generate()}

    assert {:ok, %{default_name: "Jido", completed?: false, owner?: false, can_scan?: can_scan?}} =
             Link.onboarding({:status, nil})

    assert can_scan? == Jidoka.Authentication.local_device_authentication?()

    assert {:ok, %{owner?: true, can_scan?: true}} = Link.onboarding({:status, owner})
    assert {:ok, %{owner?: false}} = Link.onboarding({:status, other_user})

    for caller <- [nil, other_user, %{owner | node_owner: false}] do
      assert {:error, :owner_required} = Link.onboarding({:providers, caller})

      assert {:error, :owner_required} =
               Link.onboarding({:put_credential, caller, "openai", "test-key"})

      assert {:error, :owner_required} = Link.onboarding({:finish, caller, "Desk", @model})
    end

    assert {:ok, []} = Link.agents(:list)
    assert {:deny, :setup_required} = Link.onboarding({:access, :protected, owner})
  end

  test "a failed probe leaves setup open and a new model can finish it", %{owner: owner} do
    assert :ok = Jidoka.put_inference_model_alias("fast", @model)

    assert {:error, :unavailable} =
             Jidoka.finish_onboarding(owner, "Desk", @model,
               probe: fn @model -> {:error, :unavailable} end
             )

    assert {:ok, %{completed?: false, agent_id: nil}} = Link.onboarding({:status, owner})
    assert {:ok, []} = Link.agents(:list)

    assert {:ok, %{agent_id: @operator}} =
             Jidoka.finish_onboarding(owner, " Desk ", @other_model,
               probe: fn @other_model -> :ok end
             )

    assert {:ok, %{completed?: true, agent_id: @operator}} = Link.onboarding({:status, owner})
    assert {:ok, %{"fast" => @model}} = Jidoka.inference_model_aliases()

    assert {:ok,
            [%{id: @operator, definition_version: 1, document: %{"name" => "Desk"} = document}]} =
             Link.agents(:list)

    assert Enum.any?(document["definition"]["definition"]["plugins"], fn plugin ->
             get_in(plugin, ["data", "config", "model"]) == @other_model
           end)
  end

  test "a failed completion write rolls back the revision and allows a retry", %{owner: owner} do
    Mimic.expect(Settings, :put, fn @completion, true, _opts ->
      {:error, :settings_storage_error}
    end)

    assert {:error, :settings_storage_error} = finish(owner)
    assert {:error, :agent_not_found} = Jidoka.get_agent_definition(@operator)
    assert {:ok, %{completed?: false}} = Jidoka.onboarding_status(owner)

    Mimic.expect(Settings, :put, fn key, value, opts ->
      Mimic.call_original(Settings, :put, [key, value, opts])
    end)

    assert {:ok, %{agent_id: @operator}} = finish(owner)
    assert {:ok, [%{definition_version: 1}]} = Jidoka.agent_definition_history(@operator)
  end

  test "concurrent finishes and a later retry share one Operator", %{owner: owner} do
    supervisor = start_supervised!(Task.Supervisor)
    test = self()

    first =
      Task.Supervisor.async_nolink(supervisor, fn ->
        Jidoka.finish_onboarding(owner, "Jido", @model,
          probe: fn @model ->
            send(test, {:checking_model, self()})

            receive do
              :verified -> :ok
            end
          end
        )
      end)

    assert_receive {:checking_model, probe}

    second =
      Task.Supervisor.async_nolink(supervisor, fn ->
        send(test, :second_started)

        Jidoka.finish_onboarding(owner, "Other", @other_model,
          probe: fn _ -> send(test, :duplicate_probe) end
        )
      end)

    assert_receive :second_started
    send(probe, :verified)
    result = {:ok, %{agent_id: @operator}}
    assert ^result = Task.await(first)
    assert ^result = Task.await(second)
    assert ^result = Link.onboarding({:finish, owner, "Another name", @other_model})
    refute_received :duplicate_probe

    assert {:ok, [%{definition_version: 1, document: %{"name" => "Jido"}}]} =
             Jidoka.agent_definition_history(@operator)
  end

  test "generic authoring cannot use the Operator identity or its code definition", %{
    owner: owner
  } do
    blank = JidokaTest.DefinitionFixtures.document(@operator, "Other")
    assert {:error, :reserved_agent} = Link.agents({:create_document, blank})

    scope = Link.authentication({:scope, owner})
    assert {:ok, context} = Link.authentication({:agent_context, scope, @operator})

    assert {:error, %{"code" => "reserved_agent"}} =
             Link.agents(context, {:create_blank, @operator, "Other"})

    assert {:ok, %{agent_id: @operator}} = finish(owner)
    assert {:ok, %{"document" => document}} = Link.agents(context, {:get, @operator})

    assert {:error, %{"code" => "reserved_agent"}} =
             Link.agents(context, {:revise, @operator, %{document | "name" => "Other"}, 1})

    assert {:error, :reserved_agent} = Link.agents({:restore, @operator, 1, 1})

    assert {:error, %{"code" => "unknown_operation"}} = Link.agents({:delete, @operator})
    assert {:ok, %{"document" => ^document}} = Link.agents(context, {:get, @operator})

    assert {:error, :reserved_agent} =
             Link.agents({:create_document, %{document | "id" => "copy"}})
  end

  test "a previously stored Agent at the reserved ID is preserved", %{owner: owner} do
    document = JidokaTest.DefinitionFixtures.document(@operator, "Existing")

    assert {:ok, _record} =
             Ash.create(
               Jidoka.Agents.Revision,
               %{agent_id: @operator, version: 1, document: document},
               action: :append,
               authorize?: false
             )

    assert {:error, :operator_conflict} = finish(owner)
    assert {:ok, %{completed?: false, agent_id: nil}} = Link.onboarding({:status, owner})
    assert {:ok, %{document: ^document}} = Jidoka.get_agent_definition(@operator)
  end

  test "a completed installation without an Operator keeps its existing entry", %{owner: owner} do
    assert :ok = Settings.put(@completion, true)
    assert :allow = Link.onboarding({:access, :protected, owner})
    assert {:ok, %{completed?: true, agent_id: nil}} = Link.onboarding({:status, owner})
    assert {:error, :already_complete} = finish(owner)
    assert {:ok, []} = Link.agents(:list)
  end

  test "the Operator applies its code definition and replies through its saved model", %{
    owner: owner
  } do
    Mimic.set_mimic_global()
    test = self()

    Mimic.stub(ReqLLM, :generate_text, fn model, context, _opts ->
      send(test, {:operator_request, model, ReqLLM.Context.to_list(context)})

      {:ok,
       %ReqLLM.Response{
         id: Jido.Id.uuid7(),
         model: model,
         context: context,
         finish_reason: :stop,
         message: ReqLLM.Context.assistant("Hello from Operator")
       }}
    end)

    assert {:ok, %{agent_id: @operator}} =
             Jidoka.finish_onboarding(owner, "Desk", @model, probe: fn @model -> :ok end)

    assert {:ok, %{document: document}} = Jidoka.get_agent_definition(@operator)

    plugin =
      Enum.find(document["definition"]["definition"]["plugins"], &(&1["id"] == "jido.ai/agent"))

    previous_plugin =
      plugin
      |> put_in(["data", "reasoning"], %{"id" => "jido.ai/reasoning/react", "vsn" => 1})
      |> update_in(["data", "config"], &Map.delete(&1, "instructions"))
      |> update_in(["data", "tools"], fn tools ->
        Enum.filter(tools, &(&1["id"] == "jidoka/chat/read-history"))
      end)

    previous = put_in(document, ["definition", "definition", "plugins"], [previous_plugin])
    refute previous == document

    assert {:ok, _revision} =
             Ash.create(
               Jidoka.Agents.Revision,
               %{agent_id: @operator, version: 2, document: previous},
               action: :append,
               authorize?: false
             )

    start_supervised!(Jidoka.Jido)

    assert {:ok, %{definition_version: 2}} =
             Jidoka.Runtime.activate_agent(@operator, definition_version: 2)

    assert {:ok, %{id: room}} = Link.chat({:open_agent_dm, owner, @operator})
    assert :ok = Link.chat({:subscribe, owner, room})
    assert {:ok, %{id: trigger}} = Link.chat({:post, owner, room, %{text: "Hello"}, "hello"})
    assert_receive {:chat_changed, ^room}

    start_supervised!(Jidoka.Runtime.chat_reply_child())

    assert_receive {:operator_request, model, messages}, 5_000
    assert model == @model or match?(%LLMDB.Model{provider: :openai, id: "gpt-5-mini"}, model)

    assert Enum.any?(messages, fn
             %{role: :system, content: parts} ->
               Enum.any?(parts, &String.contains?(&1.text, "You are The Operator"))

             _message ->
               false
           end)

    assert_receive {:chat_changed, ^room}, 5_000

    assert {:ok, %{definition_version: 3, document: ^document}} =
             Jidoka.get_agent_definition(@operator)

    assert {:ok, %{definition_version: 3}} =
             Jidoka.Runtime.activate_agent(@operator, definition_version: 3)

    assert {:ok, %{messages: messages}} =
             Link.chat({:history, owner, room, {:thread, trigger, []}})

    assert Enum.any?(messages, &(&1.author.id == @operator && &1.text == "Hello from Operator"))
  end

  defp finish(owner), do: Jidoka.finish_onboarding(owner, "", @model, probe: fn @model -> :ok end)
end
