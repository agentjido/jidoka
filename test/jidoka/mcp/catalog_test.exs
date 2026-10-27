defmodule Jidoka.MCP.CatalogTest do
  use ExUnit.Case, async: true

  alias Jidoka.MCP.Catalog

  test "lists paged Jido Connect catalog summaries" do
    assert {:ok, %{"items" => [item], "limit" => 1, "offset" => 0, "total" => total}} =
             Catalog.list(%{"limit" => 1})

    assert total > 1
    assert is_binary(item["ref"])
    assert item["provider"] == "mcp"
  end

  test "searches and filters catalog summaries" do
    assert {:ok, %{"items" => items, "query" => "resource", "total" => total}} =
             Catalog.search(%{"query" => "resource", "provider" => "mcp", "type" => "action"})

    assert total > 0
    assert Enum.all?(items, &(&1["provider"] == "mcp" and &1["type"] == "action"))
    assert Enum.all?(items, &is_number(&1["score"]))
  end

  test "gets one complete item by stable ref" do
    assert {:ok, %{"item" => item}} =
             Catalog.get(%{"ref" => "mcp:action:mcp.resources.list"})

    assert item["ref"] == "mcp:action:mcp.resources.list"
    assert item["input_json_schema"]["type"] == "object"
  end

  test "rejects invalid input without creating atoms" do
    unknown = "provider-#{System.unique_integer([:positive])}"

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end

    assert {:ok, %{"items" => [], "total" => 0}} =
             Catalog.list(%{"provider" => unknown})

    assert {:error, %{code: "invalid_type"}} = Catalog.list(%{"type" => "mutation"})
    assert {:error, %{code: "invalid_limit"}} = Catalog.list(%{"limit" => 201})

    assert_raise ArgumentError, fn -> String.to_existing_atom(unknown) end
  end
end
