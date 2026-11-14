defmodule Jidoka.IngressTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Agents
  alias Jidoka.Ingress
  alias Jidoka.Ingress.Store
  alias Jidoka.Runtime
  alias JidokaTest.AgentDocuments

  setup do
    :ok = Runtime.reconcile([])

    on_exit(fn ->
      if Process.whereis(Jidoka.Jido), do: Runtime.reconcile([])
    end)

    :ok
  end

  test "one Agent has one deterministic durable Inbox" do
    id = unique_id("durable")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Durable"))

    assert {:ok, inbox} = Ingress.get(id)
    assert inbox.id == id
    assert inbox.agent_id == id
    assert inbox.address == "jidoka://agents/#{id}/ingress"
    assert inbox.status == :active

    assert {:ok, ^inbox} = Ingress.get(id)
    assert {:error, :agent_not_found} = Ingress.get("missing")
  end

  test "put keeps the complete Signal envelope and deduplicates its identity" do
    id = unique_id("envelope")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Envelope"))

    signal =
      Signal.new!("agent.greet", %{"message" => "Hello"},
        source: "/tests/ingress",
        subject: "customer/42",
        extensions: %{"traceid" => "trace-123"}
      )

    assert {:ok, {:created, created}} = Ingress.put(id, signal)
    assert created.agent_id == id
    assert created.envelope == Signal.Codec.to_map(signal)
    assert created.state == :available

    assert {:ok, {:duplicate, duplicate}} = Ingress.put(id, Signal.Codec.to_map(signal))
    assert duplicate.id == created.id

    assert {:ok, [listed]} = Ingress.list(id)
    assert listed.id == created.id
    refute Map.has_key?(listed, :envelope)

    assert {:ok, [accepted]} = Ingress.lifecycle(created.id)
    assert accepted.transition == "accepted"
    assert accepted.to_state == "available"
  end

  test "pause controls consumption but continues to buffer Signals" do
    id = unique_id("pause")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Pause"))
    assert {:ok, %{status: :paused}} = Ingress.pause(id)

    signal = Signal.new!("agent.greet", %{"message" => "Wait"}, source: "/tests/pause")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:error, :inbox_paused} = Store.claim_next(id)
    assert {:ok, %{state: :available}} = Ingress.get_item(item.id)

    assert {:ok, %{status: :active}} = Ingress.resume(id)
    assert {:ok, %{claim_id: claim_id}} = Store.claim_next(id)
    assert {:ok, %{state: :completed}} = Store.complete(claim_id)
  end

  test "an Inbox survives hibernate and thaw for the same Agent ID" do
    id = unique_id("hibernate")

    assert {:ok, _instance} =
             Agents.create_and_enable(AgentDocuments.greeter(id, "Hibernate"), jido: Jidoka.Jido)

    signal = Signal.new!("agent.greet", %{"message" => "Later"}, source: "/tests/hibernate")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:ok, stable_ref} = Jido.agent_address(Jidoka.Jido, id)
    assert {:ok, _instance} = Agents.hibernate(id, jido: Jidoka.Jido)
    assert {:ok, %{agent_id: ^id, state: :available}} = Ingress.get_item(item.id)
    assert {:ok, _instance} = Agents.thaw(id, jido: Jidoka.Jido)
    assert {:ok, ^stable_ref} = Jido.agent_address(Jidoka.Jido, id)
    assert {:ok, %{agent_id: ^id, state: :available}} = Ingress.get_item(item.id)
  end

  test "an Inbox survives an Agent projection rebuild" do
    id = unique_id("rebuild")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Rebuild"))

    signal = Signal.new!("agent.greet", %{"message" => "Keep"}, source: "/tests/rebuild")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)

    assert {:ok, %{agents: 1}} = Agents.rebuild_projection()
    assert {:ok, %{agent_id: ^id, state: :available}} = Ingress.get_item(item.id)
  end

  test "a terminal item can be retried or discarded" do
    id = unique_id("terminal")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Terminal"))

    signal = Signal.new!("agent.greet", %{"message" => "Again"}, source: "/tests/terminal")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:ok, %{claim_id: claim_id}} = Store.claim_next(id)
    assert {:ok, :busy} = Store.claim_next(id)

    assert {:ok, %{state: :dead_letter}} =
             Store.fail(claim_id, "test_failure", %{}, permanent: true)

    assert {:ok, %{state: :available, attempt_count: 0}} = Ingress.retry(item.id)
    assert {:ok, %{state: :discarded}} = Ingress.discard(item.id)
  end

  test "an expired final lease moves the item to the dead letter state" do
    id = unique_id("expired")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Expired"))

    signal = Signal.new!("agent.greet", %{"message" => "Expire"}, source: "/tests/expired")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:ok, %{claim_id: _claim_id}} = Store.claim_next(id, lease_ms: 0, max_attempts: 1)
    assert {:ok, :empty} = Store.claim_next(id, max_attempts: 1)

    assert {:ok, %{state: :dead_letter, attempt_count: 1, failure_code: "lease_expired"}} =
             Ingress.get_item(item.id)
  end

  test "rotating an ingress token revokes the old token" do
    id = unique_id("token")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Token"))

    assert {:ok, first} = Ingress.rotate_token(id)
    assert String.starts_with?(first.token, "jidoka_ingress_")
    assert :ok = Ingress.authenticate(id, first.token)

    assert {:ok, second} = Ingress.rotate_token(id)
    assert second.token != first.token
    assert {:error, :invalid_inbox_token} = Ingress.authenticate(id, first.token)
    assert :ok = Ingress.authenticate(id, second.token)
  end

  test "archiving an Agent deletes its Inbox and buffered items" do
    id = unique_id("archive")
    assert {:ok, _instance} = Agents.create(AgentDocuments.greeter(id, "Archive"))

    signal = Signal.new!("agent.greet", %{"message" => "Remove"}, source: "/tests/archive")
    assert {:ok, {:created, item}} = Ingress.put(id, signal)
    assert {:ok, %{token: token}} = Ingress.rotate_token(id)

    assert :ok = Agents.archive(id)
    assert {:error, :inbox_not_found} = Store.get_inbox(id)
    assert {:error, :inbox_item_not_found} = Ingress.get_item(item.id)
    assert {:error, :invalid_inbox_token} = Ingress.authenticate(id, token)
  end

  defp unique_id(label), do: "#{label}-#{System.unique_integer([:positive])}"
end
