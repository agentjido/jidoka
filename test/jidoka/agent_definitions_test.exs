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

  test "stores one revision with all configured capabilities" do
    fields = JidokaTest.DefinitionFixtures.connected_chat_fields("summarizer")
    assert {:ok, preview} = Jidoka.preview_agent_definition({:new, fields})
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
end
