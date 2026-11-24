defmodule Jidoka.AgentDefinitionsTest do
  use Jidoka.StorageCase, async: false

  test "previews, stores, revises, and restores an Agent without starting its runtime" do
    assert Process.whereis(Jidoka.Jido) == nil
    assert {:ok, []} = Jidoka.list_agent_definitions()

    assert {:ok, preview} =
             Jidoka.preview_agent_definition({:new, %{"id" => "research", "name" => "Research"}})

    assert preview.document["definition"]["type"] == "jido.agent.definition"
    assert preview.effective_capabilities == []
    assert {:error, :agent_not_found} = Jidoka.get_agent_definition("research")
    assert {:ok, original} = Jidoka.create_agent(preview.document)
    assert {:ok, ^original} = Jidoka.create_agent(preview.document)
    assert {:ok, [^original]} = Jidoka.list_agent_definitions()

    assert {:ok, edited} =
             Jidoka.preview_agent_definition({:edit, "research", %{"name" => "Research desk"}})

    assert edited.changed_fields == [["name"]]
    assert edited.base_stream_version == 1

    assert {:ok, revised} =
             Jidoka.revise_agent("research", edited.document, expected_stream_version: 1)

    assert revised.definition_version == 2

    assert {:ok, ^revised} =
             Jidoka.revise_agent("research", edited.document, expected_stream_version: 1)

    assert {:error, {:agent_stream_conflict, 2}} =
             Jidoka.revise_agent("research", original.document, expected_stream_version: 1)

    assert {:ok, restored} = Jidoka.restore_agent("research", 1, expected_stream_version: 2)
    assert restored.restored_from_definition_version == 1
    assert restored.document == original.document
    assert restored.stream_version == 3
    assert {:ok, [^original, ^revised, ^restored]} = Jidoka.agent_definition_history("research")
    assert {:ok, ^restored} = Jidoka.get_agent_definition("research")
    assert {:ok, [^restored]} = Jidoka.list_agent_definitions()
    assert Process.whereis(Jidoka.Jido) == nil
  end

  test "concurrent edits of one version store one revision" do
    document = JidokaTest.DefinitionFixtures.document("concurrent", "Original")
    assert {:ok, _} = Jidoka.create_agent(document)

    results =
      ["First", "Second"]
      |> Enum.map(fn name ->
        Task.async(fn ->
          Jidoka.revise_agent("concurrent", %{document | "name" => name},
            expected_stream_version: 1
          )
        end)
      end)
      |> Task.await_many()

    assert [{:ok, revision}] = Enum.filter(results, &match?({:ok, _}, &1))
    assert {:error, {:agent_stream_conflict, 2}} in results
    assert {:ok, [_, ^revision]} = Jidoka.agent_definition_history("concurrent")
  end

  test "searches the catalog by exact references and stable pages" do
    assert {:ok, %{items: templates}} =
             Jidoka.agent_authoring_options(%{"kind" => "agent"})

    template_ids = Enum.map(templates, & &1["id"])
    assert "fixture/action-session" in template_ids
    assert "fixture/ai-session" in template_ids

    assert {:ok, first} = Jidoka.agent_authoring_options(%{"kind" => "plugin", "limit" => 1})
    assert first.total >= 3
    assert first.next_offset == 1

    assert {:ok, second} =
             Jidoka.agent_authoring_options(%{"kind" => "plugin", "limit" => 1, "offset" => 1})

    assert first.items != second.items
    assert [item] = first.items
    assert {:ok, %{"kind" => "plugin"}} = Jidoka.capability(item["key"])
    assert {:ok, %{"status" => "ready"}} = Jidoka.capability_readiness(item["key"])

    assert {:ok, %{items: [chat]}} =
             Jidoka.agent_authoring_options(%{"kind" => "plugin", "query" => "jido.chat"})

    assert chat["key"] == %{"id" => "jido.chat", "vsn" => 1}

    assert {:error, :invalid_agent_authoring_options} =
             Jidoka.agent_authoring_options(%{"limit" => 0})
  end

  test "authors and stores AI, Chat, and Connect capabilities in one definition" do
    ref = %{"id" => "jido.ai/agent", "vsn" => 1}

    chat = %{"id" => "jido.chat", "vsn" => 1}
    connect = %{"id" => "connect/fixture/fixture.item.get", "vsn" => 1}

    assert {:ok, %{"kind" => "action", "input_schema" => input_schema}} =
             Jidoka.capability(connect)

    assert Map.has_key?(input_schema["properties"], "id")
    assert {:error, :action_not_testable} = Jidoka.test_action(connect, %{"id" => "item"}, %{})

    client =
      tagged_map(%{
        "adapter" => tagged_atom("fixture/chat-adapter"),
        "id" => "local"
      })

    connection =
      tagged_map(%{
        "name" => tagged_atom("fixture/chat-connection"),
        "client" => client,
        "commands" => [tagged_atom("jido.chat/commands/send-message")],
        "rooms" => ["room-1"]
      })

    fields = %{
      "id" => "summarizer",
      "prompt" => "Summarize the notes.",
      "model" => "openai:gpt-5-mini",
      "capabilities" => [connect],
      "plugins" => [
        %{
          "ref" => ref,
          "config" => %{
            "reasoning" => %{"id" => "jido.ai/reasoning/react", "vsn" => 1},
            "config" => %{},
            "tools" => []
          }
        },
        %{"ref" => chat, "config" => tagged_map(%{"connections" => [connection]})}
      ]
    }

    assert {:ok, preview} = Jidoka.preview_agent_definition({:new, fields})

    assert MapSet.new(Enum.map(preview.effective_capabilities, & &1["key"])) ==
             MapSet.new([ref, chat, connect, %{"id" => "jido.ai/reasoning/react", "vsn" => 1}])

    assert %{"definition" => %{"plugins" => plugins}} = preview.document["definition"]
    assert %{"data" => %{"config" => config}} = Enum.find(plugins, &(&1["provider"] == ref))

    assert config["instructions"] == "Summarize the notes."
    assert config["model"] == "openai:gpt-5-mini"
    assert {:ok, saved} = Jidoka.create_agent(preview.document)
    assert {:ok, ^saved} = Jidoka.get_agent_definition("summarizer")
  end

  test "tests a trusted workbench Action" do
    ref = %{"id" => "fixture/versioned-action", "vsn" => 1}

    assert {:ok, %{"output" => %{"value" => 7, "version" => 1}}} =
             Jidoka.test_action(ref, %{"value" => 7}, %{})
  end

  test "rejects malformed JSON and literal credentials" do
    assert {:ok, preview} = Jidoka.preview_agent_definition({:new, %{"id" => "safe"}})

    assert {:error, %{issues: [%{code: :invalid_json}]}} =
             Jidoka.create_agent(%{preview.document | "definition" => [1 | 2]})

    assert {:error, %{issues: [%{code: :literal_credential}]} = error} =
             Jidoka.create_agent(%{preview.document | "definition" => %{"api_key" => "private"}})

    refute inspect(error) =~ "private"
    assert {:ok, []} = Jidoka.list_agent_definitions()
  end

  defp tagged_map(fields) do
    %{
      "$type" => "map",
      "entries" =>
        Enum.map(fields, fn {key, value} ->
          %{"key" => tagged_atom("jidoka/keys/" <> key), "value" => value}
        end)
    }
  end

  defp tagged_atom(id), do: %{"$type" => "atom", "id" => id, "vsn" => 1}
end
