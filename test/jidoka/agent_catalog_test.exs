defmodule Jidoka.AgentCatalogTest do
  use ExUnit.Case, async: false

  @moduletag :unit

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

  test "shows trusted Action schemas and runs only workbench-approved versions" do
    unless Process.whereis(Jido.Exec.TaskSupervisor) do
      start_supervised!({Task.Supervisor, name: Jido.Exec.TaskSupervisor})
    end

    id = "fixture/versioned-action"
    ref = %{id: id, vsn: 1}

    assert {:ok,
            %{
              "key" => %{"id" => ^id, "vsn" => 1},
              "workbench_testable" => true,
              "input_schema" => %{"properties" => %{"value" => %{"type" => "integer"}}},
              "output_schema" => %{"properties" => %{"version" => %{"const" => 1}}}
            }} = Jidoka.capability(ref)

    assert {:ok, %{"output" => %{"value" => 12, "version" => 1}}} =
             Jidoka.test_action(id, %{"value" => 12}, %{})

    assert {:error, :invalid_action_test} =
             Jidoka.test_action(ref, %{"value" => 1, value: 1}, %{})

    assert {:error, :invalid_action_test} = Jidoka.test_action(ref, %{"value" => "twelve"}, %{})
    assert {:error, :invalid_action_test} = Jidoka.test_action(ref, %{"value" => 12}, [])
    assert {:error, :unknown_capability} = Jidoka.test_action({id, 99}, %{}, %{})
    assert {:error, :unknown_capability} = Jidoka.test_action(%{"id" => id}, %{}, %{})
    assert {:error, :action_not_testable} = Jidoka.test_action("fixture/session-reply", %{}, %{})
    assert {:error, :action_not_testable} = Jidoka.test_action("jido.chat", %{}, %{})
  end

  test "filters model entries by authoring eligibility and rejects unknown filters" do
    models = ["openai:gpt-5-mini", "anthropic:claude-haiku-4-5"]
    filters = %{"kind" => "model", "query" => "GPT mini", "available" => true}

    assert {:ok, %{items: [model], total: 1, next_offset: nil}} =
             Jidoka.Agents.authoring_options(
               Map.put(filters, "assignable_to_agent", false),
               models
             )

    assert %{
             "id" => "openai:gpt-5-mini",
             "kind" => "model",
             "assignable_to_agent" => false,
             "readiness" => %{"status" => "ready", "reasons" => []}
           } = model

    assert {:ok, %{items: [], total: 0}} =
             Jidoka.Agents.authoring_options(
               Map.put(filters, "assignable_to_agent", true),
               models
             )

    assert {:error, :invalid_agent_authoring_options} =
             Jidoka.agent_authoring_options(%{"kind" => "plugin", "available" => "true"})

    assert {:error, :invalid_agent_authoring_options} =
             Jidoka.agent_authoring_options(%{"kind" => "plugin", "unknown" => true})

    assert {:error, :invalid_agent_authoring_options} = Jidoka.agent_authoring_options([])
  end
end
