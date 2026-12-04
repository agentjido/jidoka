defmodule Jidoka.Agents.OperatorRevisionsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Agents
  alias Jidoka.Agents.{Domain, Revision}

  @model "openai:gpt-5-mini"
  @next_model "openai:gpt-4o-mini"
  @opts [domain: Domain, authorize?: false]

  test "updates the saved model and effort while preserving schedules and the original revision" do
    base = install()
    read(base)

    expect(Ash, :read_one, fn %Ash.Query{resource: Revision, limit: 1}, @opts -> {:ok, base} end)

    expect(Ash, :create, fn Revision, attrs, opts ->
      assert %{agent_id: "operator", version: 2, restored_from: nil, document: next} = attrs
      assert next["name"] == "Review Operator"
      assert next["schedules"] == base.document["schedules"]
      assert opts[:action] == :append
      send(self(), {:configured, next})
      {:ok, %{base | document: next, version: 2}}
    end)

    assert {:ok, %{definition_version: 2, document: changed}} =
             Agents.configure_operator_model(@next_model, :medium)

    assert_received {:configured, ^changed}

    read(%{base | document: changed, version: 2})
    read(base)

    assert {:ok,
            %{
              saved: %{model: @next_model, reasoning_effort: "medium", stream_version: 2},
              base: %{model: @model, stream_version: 1},
              at_base?: false
            }} = Agents.operator_version()

    assert {:error, :invalid_model_configuration} =
             Agents.configure_operator_model(@model, :invalid)
  end

  test "a reset creates a new revision from the original setup document" do
    base = install()
    current = %{base | version: 2, document: Map.put(base.document, "name", "New name")}
    read(current)
    read(base)
    read(current)

    expect(Ash, :create, fn Revision, attrs, _opts ->
      assert attrs == %{
               agent_id: "operator",
               document: base.document,
               version: 3,
               restored_from: 1
             }

      {:ok, %{base | version: 3, restored_from: 1}}
    end)

    document = base.document

    assert {:ok,
            %{definition_version: 3, restored_from_definition_version: 1, document: ^document}} =
             Agents.reset_operator(2)
  end

  test "rejects a saved document that does not match the reserved Operator" do
    existing = %Revision{agent_id: "operator", version: 1, document: %{"id" => "operator"}}
    read(existing)
    assert {:error, :operator_conflict} = Agents.operator()

    read(existing)
    assert {:error, :operator_conflict} = Agents.install_operator("Review Operator", @model)
  end

  defp install do
    read(nil)

    expect(Ash, :create, fn Revision, attrs, _opts ->
      assert %{agent_id: "operator", version: 1, document: doc} = attrs
      assert doc["name"] == "Review Operator"
      assert [%{"id" => "status-check"}] = doc["schedules"]
      record = %Revision{agent_id: "operator", document: doc, version: 1}
      send(self(), {:operator, record})
      {:ok, record}
    end)

    assert {:ok, %{definition_version: 1}} = Agents.install_operator("Review Operator", @model)
    assert_received {:operator, record}
    record
  end

  defp read(record) do
    expect(Ash, :read_one, fn %Ash.Query{resource: Revision}, @opts -> {:ok, record} end)
  end
end
