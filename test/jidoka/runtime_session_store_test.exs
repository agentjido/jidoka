defmodule Jidoka.RuntimeSessionStoreTest do
  use Jidoka.StorageCase, async: false

  alias Jido.Persistence.{Config, Store}
  alias Jido.Session
  alias Jidoka.Runtime
  alias Jidoka.Runtime.SessionStore
  alias Jidoka.Storage

  @agent "session-owner"

  test "a v1 index cursor still pages original receipts after restart and a new write" do
    # Construct both keys and the cursor with the pre-reservation writer format.
    assert {:ok, config} = Config.open(Storage.checkpoint_adapter())
    prefix = "jidoka:runtime:headless:v1:" <> Base.url_encode64(@agent, padding: false) <> ":"

    [cursor, _] =
      for {turn, time} <- [{"first", 1_700_000_000_002}, {"second", 1_700_000_000_001}] do
        id = SessionStore.headless_id(@agent, turn)
        key = prefix <> Integer.to_string(9_999_999_999_999 - time) <> ":" <> id
        row = %{id: id, agent_id: @agent, turn_id: turn, status: "completed", updated_at: time}

        result = %{
          "session_id" => id,
          "turn_id" => turn,
          "status" => "completed",
          "output" => turn
        }

        saved =
          Session.new(id: id, now: time)
          |> append(turn)
          |> Session.put_metadata(%{"jidoka_headless" => result})
          |> Session.close()

        {:ok, head} =
          Config.encode(config, %{"agent_id" => @agent, "session" => Session.encode(saved)})

        {:ok, bytes} = Config.encode(config, row)

        assert :ok =
                 Storage.compare_and_swap_checkpoints(
                   config.store,
                   [
                     {"jidoka:runtime:session:v1:" <> id, :not_found, head},
                     {key, :not_found, bytes}
                   ]
                 )

        key
      end

    assert {:ok, %{next: ^cursor}} = Runtime.headless_sessions(@agent, limit: 1)
    start_supervised!(Jidoka.Jido)
    restart_jido!()
    new = Session.new(id: SessionStore.headless_id(@agent, "latest"))
    {:ok, write} = SessionStore.prepare(@agent, new, "latest")

    updated =
      new
      |> append("latest")
      |> Session.put_metadata(%{
        "jidoka_headless" => %{"turn_id" => "latest", "status" => "completed"}
      })
      |> Session.close()

    assert :ok = SessionStore.append(write, "latest", updated)

    assert {:ok, %{sessions: [%{turn_id: "second"}], next: nil}} =
             Runtime.headless_sessions(@agent, after: cursor)

    assert {:ok, %{"output" => "second"}} = Runtime.headless_outcome(@agent, "second")
  end

  test "tied run timestamps page by Session ID across a restart" do
    time = System.system_time(:millisecond)

    ids =
      for turn <- ["first", "second"] do
        id = SessionStore.headless_id(@agent, turn)
        empty = Session.new(id: id, now: time)
        assert {:ok, write} = SessionStore.prepare(@agent, empty, turn)

        one =
          empty
          |> append(turn)
          |> Session.put_metadata(%{
            "jidoka_headless" => %{"turn_id" => turn, "status" => "completed"}
          })
          |> Session.close()

        assert :ok = SessionStore.append(write, turn, %{one | updated_at: time})
        id
      end

    [first, second] = Enum.sort(ids)

    assert {:ok, %{sessions: [%{id: ^first}], next: cursor}} =
             SessionStore.list_headless(@agent, limit: 1)

    start_supervised!(Jidoka.Jido)
    restart_jido!()

    assert {:ok, %{sessions: [%{id: ^second}], next: nil}} =
             SessionStore.list_headless(@agent, after: cursor, limit: 1)
  end

  test "a changed token rolls back the new block and index even with unchanged head bytes" do
    turn = "reserved"
    id = SessionStore.headless_id(@agent, turn)
    empty = Session.new(id: id)
    assert :ok = SessionStore.subscribe_headless(@agent)
    assert {:ok, prepared} = SessionStore.prepare(@agent, empty, turn)
    assert {:ok, stale} = SessionStore.reserve_run(prepared, turn, "hash", 1)
    key = "jidoka:runtime:session:v1:" <> id
    assert {:ok, bytes, token} = Store.read(stale.config.store, key)
    assert :ok = Storage.compare_and_swap_checkpoints(stale.config.store, [{key, token, bytes}])
    assert {:ok, before} = Storage.checkpoint_records()

    session =
      empty
      |> append("Once")
      |> Session.put_metadata(%{
        "jidoka_request" => stale.request,
        "jidoka_headless" => %{"turn_id" => turn, "status" => "completed"}
      })
      |> Session.close()

    assert {:error, :session_conflict} = SessionStore.append(stale, turn, session)
    assert {:ok, ^before} = Storage.checkpoint_records()
    refute_received {:jidoka, :agent_run_saved, _, _}
    assert {:pending, fresh} = SessionStore.headless_request(@agent, turn, "hash")
    assert :ok = SessionStore.append(fresh, turn, session)
    assert_received {:jidoka, :agent_run_saved, @agent, ^turn}
    assert {:ok, %{sessions: [%{turn_id: ^turn}]}} = SessionStore.list_headless(@agent, [])
  end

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
