defmodule Jidoka.Actors.RuntimeBoundaryTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Actors
  alias Jidoka.Actors.{Lowerer, StoredActor}
  alias JidokaTest.{ActorDocuments, ScriptedJido}

  setup do
    ScriptedJido.start_pool!()
  end

  test "create, enable, list, get, and call use the selected runtime boundary" do
    id = "scripted"
    document = ActorDocuments.greeter(id, "Scripted")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, created} = Actors.create_and_enable(document, jido: ScriptedJido)
    assert created.id == id
    assert created.status == :running
    assert created.runtime.state["greetings"] == 0

    assert {:ok, [listed]} = Actors.list(jido: ScriptedJido)
    assert listed.id == id

    assert {:ok, fetched} = Actors.get(id, jido: ScriptedJido)
    assert fetched.status == :running

    ScriptedJido.put(%{call: {:ok, live, []}})

    assert {:ok, %Jido.Agent{id: ^id}} =
             Actors.call(id, "actor.greet", %{"message" => "Hello"}, jido: ScriptedJido)
  end

  test "hibernate, thaw, disable, and archive keep stored intent explicit" do
    id = "lifecycle-scripted"
    document = ActorDocuments.greeter(id, "Lifecycle")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, _actor} = Actors.create_and_enable(document, jido: ScriptedJido)
    assert {:ok, %{status: :running}} = Actors.hibernate(id, jido: ScriptedJido)
    assert {:ok, %{status: :running}} = Actors.thaw(id, jido: ScriptedJido)

    ScriptedJido.put(%{
      hibernate: fn _ref, _opts ->
        ScriptedJido.put(%{resolve: {:error, :not_found}, list_agents: []})
        :ok
      end
    })

    assert {:ok, disabled} = Actors.disable(id, jido: ScriptedJido)
    assert disabled.status == :saved
    refute disabled.stored.enabled

    assert :ok = Actors.archive(id, jido: ScriptedJido)
    assert {:error, :actor_not_found} = Actors.get(id, jido: ScriptedJido)
  end

  test "activation changes and reconciliation work through a scripted live Actor" do
    id = "activation-scripted"
    document = ActorDocuments.greeter(id, "Activation")

    assert {:ok, saved} = Actors.create(document, jido: ScriptedJido)
    assert saved.stored.activation == :lazy

    assert {:ok, eager} = Actors.set_activation(id, :eager, jido: ScriptedJido)
    assert eager.stored.activation == :eager
    assert eager.status == :saved

    live = live_agent(document, activation: :eager)
    configure_live(id, live)

    assert {:ok, enabled} = Actors.enable(id, jido: ScriptedJido)
    assert enabled.status == :running
    assert :ok = Actors.reconcile(jido: ScriptedJido)

    assert {:error, :actor_must_be_disabled} =
             Actors.set_activation(id, :lazy, jido: ScriptedJido)
  end

  test "runtime failures are returned with committed Actor state" do
    id = "runtime-failure"
    document = ActorDocuments.greeter(id, "Runtime Failure")
    live = live_agent(document)
    configure_live(id, live)

    assert {:ok, _created} = Actors.create(document, jido: ScriptedJido)
    ScriptedJido.put(%{list_agents: {:error, :registry_failed}})

    assert {:error, {:actor_enabled_but_not_materialized, ^id, _reason}} =
             Actors.enable(id, jido: ScriptedJido)

    assert {:ok, stored} = Jidoka.Actors.Store.get(id)
    assert stored.enabled
  end

  test "public views contain disabled live membership and atom runtime errors" do
    id = "view-errors"
    document = ActorDocuments.greeter(id, "View Errors")
    live = live_agent(document)

    assert {:ok, _created} = Actors.create(document, jido: ScriptedJido)
    ScriptedJido.put(%{resolve: {:ok, self()}, agent: live})

    assert {:ok, disabled_live} = Actors.get(id, jido: ScriptedJido)
    assert disabled_live.status == :unavailable
    assert disabled_live.runtime.error == %{"code" => "actor_disabled_member"}

    ScriptedJido.put(%{agent: {:error, :offline}})
    assert {:ok, unavailable} = Actors.get(id, jido: ScriptedJido)
    assert unavailable.runtime.error == %{"code" => "offline"}
  end

  defp configure_live(id, live) do
    ScriptedJido.put(%{
      resolve: {:ok, self()},
      agent: live,
      list_agents: [{id, self()}],
      hibernate: :ok
    })
  end

  defp live_agent(document, opts \\ []) do
    activation = Keyword.get(opts, :activation, :lazy)
    {:ok, lowered} = Lowerer.lower(document, activation: activation)
    stored = StoredActor.from_document(lowered.document, activation, DateTime.utc_now())
    {:ok, derived} = Lowerer.lower(%{stored | enabled: true})
    {:ok, live} = Jido.Agent.instantiate(derived.jido_definition, id: derived.id)
    live
  end
end
