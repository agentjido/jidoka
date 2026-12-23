defmodule Jidoka.AgentDefinitionUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Agents.{Catalog, Definition}
  alias JidokaTest.DefinitionFixtures

  @moduletag :unit
  @template %{"id" => "fixture/ai-session", "vsn" => 1}
  @action %{"id" => "fixture/versioned-action", "vsn" => 1}

  test "an instance resolves only the exact stored template and requires its declared code" do
    document = DefinitionFixtures.document("draft", "Draft", @template)

    saved = %{
      agent_id: "draft",
      version: 3,
      document: document,
      restored_from: nil,
      inserted_at: nil
    }

    expect(Ash, :read_one, fn _, _ -> {:ok, saved} end)

    assert {:ok, %{definition_version: 3}, %Jido.Agent{id: nil}} =
             Jidoka.Agents.instance_revision("draft", 3)

    owner = %{"app" => "example", "module" => "Elixir.Removed"}
    unavailable = Map.put(document, "_jidoka_code_owner", owner)
    expect(Ash, :read_one, fn _, _ -> {:ok, %{saved | document: unavailable}} end)

    assert {:error, {:incompatible_definition, "draft", 3}} =
             Jidoka.Agents.instance_revision("draft", 3)

    expect(Ash, :read_one, fn _, _ -> {:ok, nil} end)

    assert {:error, :agent_definition_version_not_found} =
             Jidoka.Agents.instance_revision("draft", 4)

    expect(Ash, :read_one, fn _, _ -> {:error, :offline} end)
    assert {:error, :agent_storage_error} = Jidoka.Agents.instance_revision("draft", 3)

    assert {:error, :invalid_agent_definition_version} =
             Jidoka.Agents.instance_revision("draft", 0)
  end

  test "previews an Agent with AI, Chat, and Connect capabilities" do
    fields = DefinitionFixtures.connected_chat_fields("summarizer")
    assert {:ok, preview} = Jidoka.preview_agent_definition({:new, fields})

    expected =
      for id <-
            ~w(jido.ai/agent jido.chat connect/fixture/fixture.item.get jido.ai/reasoning/react),
          into: MapSet.new(),
          do: %{"id" => id, "vsn" => 1}

    assert MapSet.new(preview.effective_capabilities, & &1["key"]) == expected

    assert %{"model" => "openai:gpt-5-mini", "prompt" => "Summarize the notes."} =
             Definition.editor_fields(preview.document)
  end

  test "describes a Connect capability and rejects workbench execution" do
    connect = %{"id" => "connect/fixture/fixture.item.get", "vsn" => 1}

    assert {:ok, %{"kind" => "action", "input_schema" => %{"properties" => %{"id" => _}}}} =
             Jidoka.capability(connect)

    assert {:error, :action_not_testable} = Jidoka.test_action(connect, %{"id" => "item"}, %{})
  end

  test "selects exact templates and rejects invalid field and capability inputs" do
    base = %{"id" => "reviewer", "name" => "Reviewer", "template" => @template}

    for {changes, code} <- [
          {%{"id" => "bad id"}, :invalid_agent_id},
          {%{"extra" => true}, :unknown_field},
          {%{"template" => @action}, :invalid_template},
          {%{"template" => "fixture/ai-session"}, :invalid_template}
        ] do
      assert {:error, %{issues: [%{code: ^code}]}} =
               Jidoka.preview_agent_definition({:new, Map.merge(base, changes)})
    end

    document = DefinitionFixtures.document("reviewer", "Reviewer")
    catalog = Catalog.open()

    for {changes, code} <- [
          {%{"name" => ""}, :invalid_text},
          {%{"add_capabilities" => [@template]}, :invalid_tool},
          {%{"add_capabilities" => @action}, :invalid_tools},
          {%{"plugins" => %{}}, :invalid_plugins},
          {%{"plugins" => [%{"ref" => @action, "config" => %{}}]}, :invalid_plugin}
        ] do
      assert {:error, %{issues: [%{code: ^code}]}} = Definition.edit(document, changes, catalog)
    end
  end

  test "validates schedules and exposes only recognized editor fields" do
    schedule = %{"id" => "daily", "cron" => "0 9 * * *", "prompt" => "Review."}
    base = %{"id" => "reviewer", "name" => "Reviewer"}
    fields = Map.merge(base, %{"template" => @template, "schedules" => [schedule]})
    assert {:ok, %{document: document}} = Jidoka.preview_agent_definition({:new, fields})
    catalog = Catalog.open()

    assert %{"schedules" => [^schedule]} = Definition.editor_fields(document)

    assert {:ok, edited, _} =
             Definition.edit_fields(
               document,
               %{"model" => "openai:gpt-5-mini", "prompt" => "Review the release."},
               catalog
             )

    assert %{"model" => "openai:gpt-5-mini"} = Definition.model_config(edited)
    assert ["definition", "definition", "plugins"] in Definition.change_paths(document, edited)

    assert {:error, %{issues: [%{code: :invalid_model}]}} =
             Definition.edit_fields(document, %{"model" => "no-provider"}, catalog)

    assert {:error, %{issues: [%{code: :unknown_field}]}} =
             Definition.edit_fields(document, %{"template" => @template}, catalog)

    for input <- [[schedule, schedule], [%{schedule | "cron" => "0 9 * *"}], %{}] do
      assert {:error, %{issues: [%{code: :invalid_schedules}]}} =
               Definition.edit(document, %{"schedules" => input}, catalog)
    end

    assert {:error, %{issues: [%{code: :invalid_schedules}]}} =
             Jidoka.preview_agent_definition({:new, Map.put(base, "schedules", [schedule])})
  end

  test "redacts credential values in plain maps and encoded fields" do
    document = DefinitionFixtures.document("safe", "Safe")

    for {definition, path} <- [
          {%{"steps" => [%{"api_key" => "private-value"}]},
           ["definition", "steps", 0, "api_key"]},
          {%{
             "$type" => "map",
             "entries" => [
               %{"key" => %{"$type" => "atom", "id" => "test/token"}, "value" => "private-value"}
             ]
           }, ["definition", "entries", 0]}
        ] do
      assert {:error, %{issues: [%{code: :literal_credential, path: ^path}]} = error} =
               Jidoka.preview_agent_definition(
                 {:document, %{document | "definition" => definition}}
               )

      refute inspect(error) =~ "private-value"
    end
  end
end
