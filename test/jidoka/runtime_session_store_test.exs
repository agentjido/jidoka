defmodule Jidoka.RuntimeSessionStoreTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.{Config, Store}
  alias Jido.Session
  alias Jidoka.Runtime
  alias Jidoka.Runtime.SessionStore
  alias Jidoka.Storage

  @agent "session-owner"

  test "a stale head rolls back the Turn insert and leaves the saved history intact" do
    empty = Session.new()
    first = append(empty, "First")

    assert {:ok, write} = SessionStore.prepare(@agent, empty)
    assert :ok = SessionStore.append(write, "first", first)
    assert {:ok, before} = Storage.checkpoint_records()
    assert length(before) == 2

    assert {:error, :session_conflict} =
             SessionStore.append(write, "stale", append(empty, "Stale"))

    assert {:ok, ^before} = Storage.checkpoint_records()
    assert {:ok, ^first} = Runtime.get_session(empty.id)

    assert {:ok, current} = SessionStore.prepare(@agent, first)
    second = append(first, "Second")
    assert :ok = SessionStore.append(current, "stale", second)
    assert {:ok, ^second} = Runtime.get_session(empty.id)
  end

  test "replaying an identical append preserves the current head and rejects changed data" do
    empty = Session.new()
    first = append(empty, "First")
    second = append(first, "Second")

    assert {:ok, first_write} = SessionStore.prepare(@agent, empty)
    assert :ok = SessionStore.append(first_write, "first", first)
    assert {:ok, second_write} = SessionStore.prepare(@agent, first)
    assert :ok = SessionStore.append(second_write, "second", second)
    assert {:ok, before} = Storage.checkpoint_records()

    assert :ok = SessionStore.append(first_write, "first", first)

    assert {:error, :session_turn_conflict} =
             SessionStore.append(first_write, "first", append(empty, "Different"))

    assert {:ok, ^before} = Storage.checkpoint_records()
    assert {:ok, ^second} = Runtime.get_session(empty.id)
  end

  test "reads a previously saved Session and preserves its entries on the first append" do
    first = Session.new() |> append("Before the change")
    assert {:ok, config} = Config.open(Storage.checkpoint_adapter())

    assert {:ok, bytes} =
             Config.encode(config, %{"agent_id" => @agent, "session" => Session.encode(first)})

    assert :ok =
             Store.compare_and_swap(
               config.store,
               "jidoka:runtime:session:v1:" <> first.id,
               :not_found,
               bytes
             )

    assert {:ok, ^first} = Runtime.get_session(first.id)
    assert {:ok, write} = SessionStore.prepare(@agent, first)
    second = append(first, "After the change")
    assert :ok = SessionStore.append(write, "second", second)
    assert {:ok, ^second} = Runtime.get_session(first.id)
  end

  defp append(session, text) do
    Session.append(session, %{kind: :message, payload: %{"role" => "user", "text" => text}})
  end
end
