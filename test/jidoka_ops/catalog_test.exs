defmodule JidokaOps.CatalogTest do
  use ExUnit.Case, async: true

  alias JidokaOps.Catalog

  test "keeps registration separate from surface exposure" do
    assert length(Catalog.list()) == 5

    assert Enum.map(Catalog.list(:mcp), & &1.id) == [
             "jido-connect/catalog/list",
             "jido-connect/catalog/search",
             "jido-connect/catalog/get"
           ]

    assert Enum.map(Catalog.list(:jido_action), & &1.id) == [
             "jidoka/ops/signals/send",
             "jidoka/ops/signals/claim"
           ]
  end

  test "has unique versioned references and surface names" do
    references = Enum.map(Catalog.list(), &{&1.id, &1.vsn})
    assert Enum.uniq(references) == references

    for surface <- [:jido_action, :mcp] do
      names = Enum.map(Catalog.list(surface), &JidokaOps.Operation.surface_name(&1, surface))
      assert Enum.uniq(names) == names
    end
  end

  test "publishes descriptions without executable targets" do
    assert {:ok, operation} = JidokaOps.describe("jidoka/ops/signals/send")

    assert operation == %{
             "description" => "Put one Signal into another Agent's durable Ingress queue.",
             "effect" => "write",
             "id" => "jidoka/ops/signals/send",
             "name" => "Send a Signal",
             "principals" => ["agent"],
             "risk" => "medium",
             "surfaces" => ["jido_action"],
             "vsn" => 1
           }

    refute Map.has_key?(operation, "handler")
    refute Map.has_key?(operation, "module")
  end

  test "resolves exact and latest operation references" do
    assert {:ok, latest} = Catalog.fetch("jidoka/ops/signals/send")
    assert {:ok, exact} = Catalog.fetch({"jidoka/ops/signals/send", 1})
    assert latest == exact

    assert {:error, :unknown_operation} = Catalog.fetch("missing")
    assert {:error, :unknown_operation} = Catalog.fetch({"jidoka/ops/signals/send", 2})
  end

  test "keeps Jido Action identity aligned with operation identity" do
    for operation <- Catalog.list(:jido_action) do
      surface = Map.fetch!(operation.surfaces, :jido_action)

      authoring =
        Enum.find(
          List.wrap(surface.module.__jido_catalog_manifest__()),
          &(&1.target == surface.module)
        )

      assert authoring.id == operation.id
      assert authoring.vsn == operation.vsn
      assert surface.module.name() == surface.name
    end
  end
end
