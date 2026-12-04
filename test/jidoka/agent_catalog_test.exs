defmodule Jidoka.AgentCatalogTest do
  use ExUnit.Case, async: true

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
end
