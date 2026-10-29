defmodule Jidoka.Actors.BoundaryValidationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors
  alias Jidoka.Actors.Store

  test "Actor context rejects malformed public arguments before side effects" do
    assert_validation_error(Actors.create(%{}, [:not_a_keyword]))
    assert_validation_error(Actors.create(%{}, :not_options))
    assert_validation_error(Actors.create_and_enable(%{}, :not_options))
    assert_validation_error(Actors.revise(:not_an_id, %{}, []))
    assert {:error, :invalid_actor_definition_version} = Actors.restore(:not_an_id, 1, [])
    assert_validation_error(Actors.import_missing(:not_a_list))
    assert_validation_error(Actors.call(:not_an_id, "signal", %{}, []))
    assert_validation_error(Actors.call("actor", :not_a_signal, %{}, []))
    assert_validation_error(Actors.call("actor", "signal", :not_input, []))

    assert {:error, :actor_not_found} = Actors.definition_history(:not_an_id)
    assert {:error, :actor_not_found} = Actors.event_history(:not_an_id)
    assert {:error, :actor_not_found} = Actors.enable(:not_an_id)
    assert {:error, :actor_not_found} = Actors.disable(:not_an_id)
    assert {:error, :actor_not_found} = Actors.hibernate(:not_an_id)
    assert {:error, :actor_not_found} = Actors.thaw(:not_an_id)
    assert {:error, :actor_not_found} = Actors.archive(:not_an_id)
    assert {:error, :invalid_actor_activation} = Actors.set_activation("actor", :invalid)

    assert_validation_error(Actors.reconcile([:not_a_keyword]))

    assert {:error, :actor_not_found} = Actors.get(:not_an_id)
    assert {:error, :actor_not_found} = Actors.revise("missing", %{})
    assert {:error, :actor_not_found} = Actors.restore("missing", 1)
    assert :ok = Actors.reconcile()
    assert {:ok, []} = Actors.list()
  end

  test "Actor imports reject invalid, duplicate, and improper document lists" do
    document = JidokaTest.ActorDocuments.greeter("duplicate", "Duplicate")

    assert {:error, {:duplicate_actor_ids, ["duplicate"]}} =
             Actors.import_missing([document, document])

    assert {:error, {:invalid_actor_document, nil, _reason}} =
             Actors.import_missing([:invalid])

    assert_validation_error(Actors.import_missing([document | :invalid_tail]))
  end

  test "definition options cannot change activation" do
    document = JidokaTest.ActorDocuments.greeter("activation-option", "Activation")
    assert {:ok, _actor} = Actors.create(document)
    assert_validation_error(Actors.revise("activation-option", document, activation: :eager))
  end

  test "Actor store rejects malformed arguments and missing histories" do
    assert {:error, :actor_not_found} = Store.get(:not_an_id)
    assert {:error, :actor_not_found} = Store.definition_history(:not_an_id)
    assert {:error, :actor_not_found} = Store.event_history(:not_an_id)
    assert {:error, :actor_not_found} = Store.definition_history("missing")
    assert {:error, :actor_not_found} = Store.event_history("missing")

    assert {:error, :actor_storage_error} =
             Store.with_definition_command(:not_an_id, [], fn -> :ok end)

    assert {:error, :actor_not_found} =
             Store.with_definition_command("Not Valid", [], fn -> :ok end)

    assert {:error, :actor_storage_error} =
             Store.with_definition_command("valid", [], fn -> raise "contained" end)

    assert {:error, :actor_storage_error} =
             Store.with_definition_command("valid", [], fn -> throw(:contained) end)

    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} = Store.create(%{})
    assert {:error, {:invalid_derived_actor, :expected_derived_actor}} = Store.revise(%{})
    assert {:error, :invalid_actor_definition_version} = Store.restore("actor", 0, %{})
    assert {:error, :invalid_actor_definition_version} = Store.restore_source("actor", 0)
    assert {:error, :actor_not_found} = Store.enable(:not_an_id)
    assert {:error, :actor_not_found} = Store.disable(:not_an_id)
    assert {:error, :invalid_actor_activation} = Store.set_activation("actor", :invalid)
    assert {:error, :invalid_actor_definition_version} = Store.definition_prepared("actor", 0)
    assert {:error, :actor_not_found} = Store.archive(:not_an_id)

    assert {:error, {:invalid_derived_actor, :expected_derived_actor_list}} =
             Store.import_missing(:not_a_list)
  end

  test "store state guards return stable errors" do
    document = JidokaTest.ActorDocuments.greeter("guarded", "Guarded")
    {:ok, derived} = Jidoka.Actors.Lowerer.lower(document)
    assert {:ok, actor} = Store.create(derived)

    assert {:error, :actor_definition_not_pending} =
             Store.definition_prepared(actor.id, actor.definition_version)

    assert {:ok, enabled} = Store.enable(actor.id)
    assert {:error, :actor_must_be_disabled} = Store.archive(enabled.id)
    assert {:error, :actor_must_be_disabled} = Store.set_activation(enabled.id, :eager)

    mismatched = JidokaTest.ActorDocuments.greeter("other", "Other")
    {:ok, mismatched} = Jidoka.Actors.Lowerer.lower(mismatched)

    assert {:error, :actor_identity_mismatch} =
             Store.restore(enabled.id, 1, mismatched)
  end

  defp assert_validation_error({:error, %Jido.Error.ValidationError{}}), do: :ok
end
