defmodule Jidoka.Agents.BoundaryValidationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents
  alias Jidoka.Agents.Store

  test "Agent context rejects malformed public arguments before side effects" do
    assert_validation_error(Agents.create(%{}, [:not_a_keyword]))
    assert_validation_error(Agents.create(%{}, :not_options))
    assert_validation_error(Agents.create_and_enable(%{}, :not_options))
    assert_validation_error(Agents.revise(:not_an_id, %{}, []))
    assert {:error, :invalid_agent_definition_version} = Agents.restore(:not_an_id, 1, [])
    assert_validation_error(Agents.import_missing(:not_a_list))
    assert_validation_error(Agents.call(:not_an_id, "signal", %{}, []))
    assert_validation_error(Agents.call("agent", :not_a_signal, %{}, []))
    assert_validation_error(Agents.call("agent", "signal", :not_input, []))
    assert_validation_error(Agents.call("agent", "signal", %{}, :not_options))
    assert_validation_error(Agents.revise("agent", %{}, :not_options))
    assert_validation_error(Agents.restore("agent", 1, :not_options))
    assert_validation_error(Agents.set_activation("agent", :lazy, :not_options))

    assert {:error, :agent_not_found} = Agents.definition_history(:not_an_id)
    assert {:error, :agent_not_found} = Agents.event_history(:not_an_id)
    assert {:error, :agent_not_found} = Agents.enable(:not_an_id)
    assert {:error, :agent_not_found} = Agents.disable(:not_an_id)
    assert {:error, :agent_not_found} = Agents.hibernate(:not_an_id)
    assert {:error, :agent_not_found} = Agents.thaw(:not_an_id)
    assert {:error, :agent_not_found} = Agents.archive(:not_an_id)
    assert {:error, :invalid_agent_activation} = Agents.set_activation("agent", :invalid)

    assert_validation_error(Agents.reconcile([:not_a_keyword]))
    assert_validation_error(Agents.reconcile(:not_options))
    assert_validation_error(Agents.list(:not_options))
    assert_validation_error(Agents.get("agent", :not_options))
    assert_validation_error(Agents.enable("agent", :not_options))
    assert_validation_error(Agents.disable("agent", :not_options))
    assert_validation_error(Agents.hibernate("agent", :not_options))
    assert_validation_error(Agents.thaw("agent", :not_options))
    assert_validation_error(Agents.archive("agent", :not_options))

    assert {:error, :agent_not_found} = Agents.get(:not_an_id)
    assert {:error, :agent_not_found} = Agents.revise("missing", %{})
    assert {:error, :agent_not_found} = Agents.restore("missing", 1)
    assert :ok = Agents.reconcile()
    assert {:ok, []} = Agents.list()
  end

  test "Agent imports reject invalid, duplicate, and improper document lists" do
    document = JidokaTest.AgentDocuments.greeter("duplicate", "Duplicate")

    assert {:error, {:duplicate_agent_ids, ["duplicate"]}} =
             Agents.import_missing([document, document])

    assert {:error, {:invalid_agent_document, nil, _reason}} =
             Agents.import_missing([:invalid])

    assert_validation_error(Agents.import_missing([document | :invalid_tail]))
  end

  test "definition options cannot change activation" do
    document = JidokaTest.AgentDocuments.greeter("activation-option", "Activation")
    assert {:ok, _agent} = Agents.create(document)
    assert_validation_error(Agents.revise("activation-option", document, activation: :eager))
  end

  test "Agent store rejects malformed arguments and missing histories" do
    assert {:error, :agent_not_found} = Store.get(:not_an_id)
    assert {:error, :agent_not_found} = Store.definition_history(:not_an_id)
    assert {:error, :agent_not_found} = Store.event_history(:not_an_id)
    assert {:error, :agent_not_found} = Store.definition_history("missing")
    assert {:error, :agent_not_found} = Store.event_history("missing")

    assert {:error, :agent_storage_error} =
             Store.with_definition_command(:not_an_id, [], fn -> :ok end)

    assert {:error, :agent_not_found} =
             Store.with_definition_command("Not Valid", [], fn -> :ok end)

    assert_raise RuntimeError, "not contained", fn ->
      Store.with_definition_command("valid", [], fn -> raise "not contained" end)
    end

    assert catch_throw(
             Store.with_definition_command("valid", [], fn -> throw(:not_contained) end)
           ) ==
             :not_contained

    assert {:error, {:invalid_derived_agent, :expected_derived_agent}} = Store.create(%{})
    assert {:error, {:invalid_derived_agent, :expected_derived_agent}} = Store.revise(%{})
    assert {:error, :invalid_agent_definition_version} = Store.restore("agent", 0, %{})
    assert {:error, :invalid_agent_definition_version} = Store.restore_source("agent", 0)
    assert {:error, :agent_not_found} = Store.enable(:not_an_id)
    assert {:error, :agent_not_found} = Store.disable(:not_an_id)
    assert {:error, :invalid_agent_activation} = Store.set_activation("agent", :invalid)
    assert {:error, :invalid_agent_definition_version} = Store.definition_prepared("agent", 0)
    assert {:error, :agent_not_found} = Store.archive(:not_an_id)

    assert {:error, {:invalid_derived_agent, :expected_derived_agent_list}} =
             Store.import_missing(:not_a_list)
  end

  test "store state guards return stable errors" do
    document = JidokaTest.AgentDocuments.greeter("guarded", "Guarded")
    {:ok, derived} = Jidoka.Agents.Lowerer.lower(document)
    assert {:ok, _pending} = Store.create(derived)
    assert {:ok, agent} = Store.provisioned(derived)

    assert {:error, :agent_definition_not_pending} =
             Store.definition_prepared(agent.id, agent.definition_version)

    assert {:ok, enabled} = Store.enable(agent.id)
    assert {:error, :agent_must_be_disabled} = Store.archive(enabled.id)
    assert {:error, :agent_must_be_disabled} = Store.set_activation(enabled.id, :eager)

    mismatched = JidokaTest.AgentDocuments.greeter("other", "Other")
    {:ok, mismatched} = Jidoka.Agents.Lowerer.lower(mismatched)

    assert {:error, :agent_identity_mismatch} =
             Store.restore(enabled.id, 1, mismatched)
  end

  defp assert_validation_error({:error, %Jido.Error.ValidationError{}}), do: :ok
end
