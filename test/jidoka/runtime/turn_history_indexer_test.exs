defmodule Jidoka.Runtime.TurnHistoryIndexerTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.{Chat, Runtime, Storage}
  alias Jidoka.Runtime.SessionStore

  @turn %{id: "turn", pending_at: 0}
  @entries [%{sequence: 1, body: "Saved finding"}]

  test "requeues a rebuilt index and clears pending work only after a successful save" do
    expect(Storage, :prepare_turn_history, fn requeue -> requeue.() end)
    expect(Chat, :turn_history_work, fn :requeue -> :ok end)
    expect(Chat, :turn_history_work, fn {:pending, _now, 12} -> {:ok, [@turn]} end)
    expect(Chat, :turn_history_work, fn {:trigger_text, @turn} -> {:ok, "Prompt"} end)
    expect(SessionStore, :history_entries, fn @turn, "Prompt" -> {:ok, @entries} end)
    expect(Storage, :save_turn_history, fn @turn, @entries -> :ok end)
    expect(Chat, :turn_history_work, fn {:update, @turn, nil} -> :ok end)

    assert {:ok, 1} = Runtime.index_turn_history()
  end

  test "postpones a failed write so it can retry" do
    expect(Storage, :prepare_turn_history, fn _requeue -> :ok end)

    expect(Chat, :turn_history_work, fn {:pending, now, 12} ->
      send(self(), {:retry_at, now + 30_000})
      {:ok, [@turn]}
    end)

    expect(Chat, :turn_history_work, fn {:trigger_text, @turn} -> {:ok, "Prompt"} end)
    expect(SessionStore, :history_entries, fn @turn, "Prompt" -> {:ok, @entries} end)
    expect(Storage, :save_turn_history, fn @turn, @entries -> {:error, :history_unavailable} end)

    expect(Chat, :turn_history_work, fn {:update, @turn, retry_at} ->
      assert_received {:retry_at, ^retry_at}
      :ok
    end)

    assert {:ok, 1} = Runtime.index_turn_history()
  end

  test "does not read pending work until the backend is ready" do
    expect(Storage, :prepare_turn_history, fn _requeue -> {:error, :history_unavailable} end)
    reject(&Chat.turn_history_work/1)

    assert {:error, :history_unavailable} = Runtime.index_turn_history()
  end
end
