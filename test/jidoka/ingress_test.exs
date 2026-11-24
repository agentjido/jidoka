defmodule Jidoka.Runtime.IngressTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Signal
  alias Jidoka.Runtime.Ingress.{Domain, Item}
  alias JidokaTest.DefinitionFixtures

  test "one Agent has one deterministic durable Inbox" do
    id = "inbox-address"
    assert {:ok, _} = Jidoka.create_agent(DefinitionFixtures.document(id, "Durable"))

    assert {:ok, inbox} = Jidoka.get_inbox(id)
    assert inbox.id == id
    assert inbox.agent_id == id
    assert inbox.address == "jidoka://agents/#{id}/ingress"
    assert inbox.status == :active
    assert {:ok, ^inbox} = Jidoka.get_inbox(id)
    assert {:error, :agent_not_found} = Jidoka.get_inbox("missing")
  end

  test "stores the full CloudEvents envelope and omits it from lists" do
    id = "inbox-envelope"
    assert {:ok, _} = Jidoka.create_agent(DefinitionFixtures.document(id, "Envelope"))

    signal =
      Signal.new!("test.work", %{"message" => "Hello"},
        source: "/tests/ingress",
        subject: "customer/42",
        extensions: %{"traceid" => "trace-123"}
      )

    envelope = Signal.Codec.to_map(signal)
    assert {:ok, %{id: item, state: :queued}} = Jidoka.put_inbox_signal(id, signal)
    assert {:ok, %{id: ^item, duplicate?: true}} = Jidoka.put_inbox_signal(id, envelope)
    assert {:ok, %{envelope: ^envelope}} = Jidoka.get_inbox_item(item)
    assert {:ok, [%{id: ^item} = listed]} = Jidoka.list_inbox_items(id)
    refute Map.has_key?(listed, :envelope)

    assert {:ok, %{state: :discarded}} = Jidoka.discard_inbox_item(item)
    assert {:ok, %{id: ^item, state: :discarded}} = Jidoka.put_inbox_signal(id, envelope)
  end

  test "holds legacy items and keeps the existing bearer token valid" do
    id = "inbox-legacy"
    assert {:ok, _} = Jidoka.create_agent(DefinitionFixtures.document(id, "Legacy"))
    assert {:ok, first} = Jidoka.rotate_inbox_token(id)

    now = DateTime.utc_now()
    signal = Signal.new!("test.work", %{"value" => 1}, id: "legacy", source: "/tests/ingress")

    item =
      Ash.create!(
        Item,
        %{
          id: "old-inbox-item",
          agent_id: id,
          signal_id: signal.id,
          signal_source: signal.source,
          signal_type: signal.type,
          envelope: Signal.Codec.to_map(signal),
          state: :claimed,
          received_at: now,
          available_at: now
        },
        domain: Domain,
        action: :create,
        authorize?: false
      )

    Ash.update!(
      item,
      %{claim_id: "stale-legacy-owner", claimed_until: DateTime.add(now, -60, :second)},
      domain: Domain,
      action: :transition,
      authorize?: false
    )

    start_supervised!(Jidoka.Runtime.Supervisor)

    assert {:ok, [%{id: "old-inbox-item", state: :held}]} =
             Jidoka.list_inbox_items(id, state: :held)

    assert {:error, :inbox_item_not_retryable} = Jidoka.retry_inbox_item(item.id)
    assert {:error, :inbox_item_not_retryable} = Jidoka.discard_inbox_item(item.id)

    assert {:ok, %{id: "old-inbox-item", state: :held, duplicate?: true}} =
             Jidoka.put_inbox_signal(id, signal)

    assert :ok = Jidoka.authenticate_inbox(id, first.token)
    assert {:ok, second} = Jidoka.rotate_inbox_token(id)
    assert {:error, :invalid_inbox_token} = Jidoka.authenticate_inbox(id, first.token)
    assert :ok = Jidoka.authenticate_inbox(id, second.token)
  end
end
