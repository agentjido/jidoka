defmodule Jidoka.Runtime.SessionStoreUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jido.Persistence.{Config, Store}
  alias Jido.Session
  alias Jidoka.Runtime.SessionStore
  alias Jidoka.Storage

  @adapter {Jido.Persistence.ETS, [table: :session_store_unit]}
  @agent "reviewer"
  @id "review"
  @head "jidoka:runtime:session:v1:" <> @id
  @block "jidoka:runtime:session:block:v1:cmV2aWV3:turn:dHVybg"
  @seed "jidoka:runtime:session:block:v1:cmV2aWV3:seed"
  @token {:token, "head-token"}

  setup do
    stub(Storage, :checkpoint_adapter, fn -> @adapter end)
    {:ok, config} = Config.open(@adapter)
    %{config: config}
  end

  test "traces preserve known zero, unknown usage and attempt IDs without private data", %{
    config: config
  } do
    outcomes = [
      %{},
      %{"usage" => %{"total_tokens" => 0}},
      %{"usage" => %{"total_tokens" => 0}, "usage_available" => true},
      %{"usage" => %{"total_tokens" => 7}}
    ]

    session =
      outcomes
      |> Enum.with_index()
      |> Enum.reduce(Session.new(id: @id), fn {outcome, i}, session ->
        entry(session, :ai_model_attempt, %{
          "model_attempt_id" => "try-#{i}",
          "arguments" => "private-key-123",
          "outcome" => outcome
        })
      end)

    bytes = encode(config, %{"agent_id" => @agent, "session" => Session.encode(session)})
    stub(Store, :read, fn _, @head -> {:ok, bytes, @token} end)
    assert {:ok, %{entries: entries} = trace} = SessionStore.trace(@agent, @id)
    assert Enum.map(entries, & &1.details.usage_available) == [nil, nil, true, true]
    assert Enum.map(entries, & &1.details.total_tokens) == [nil, 0, 0, 7]
    assert Enum.map(entries, & &1.details.model_attempt_id) == ~w(try-0 try-1 try-2 try-3)
    assert Enum.all?(entries, &is_nil(&1.details.request_id))
    refute inspect(trace) =~ "private-key-123"
  end

  test "decodes legacy Session headers and exposes only the selected Agent's trace", %{
    config: config
  } do
    long = String.duplicate("a", 256)

    session =
      Session.new(
        id: @id,
        metadata: %{"chat_room_id" => "room_review", "previous_session_id" => "old"}
      )
      |> entry(:ai_model_attempt, %{
        "model" => "vendor:model",
        "req_llm_request_id" => "req",
        "model_attempt_id" => "attempt",
        "model_call" => 2,
        "model_attempt" => 1,
        "output_allowed" => false,
        "outcome" => %{
          "retryable" => true,
          "started_at_ms" => 101,
          "completed_at_ms" => 123,
          "category" => "provider",
          "finish_reason" => "stop",
          "usage" => %{"input_tokens" => 10, "output_tokens" => -1, "total_tokens" => 12}
        }
      })
      |> entry(:ai_tool_attempt, %{
        "tool_name" => "run_lua",
        "tool_call_id" => "lua-1",
        "tool_round" => 2,
        "status" => "ok",
        "duration_ms" => 5,
        "started_at_ms" => 124,
        "effects_count" => 1,
        "review" => %{"status" => "approved"},
        "output" => %{"text" => "private text"}
      })
      |> entry(:ai_request_outcome, %{
        "reason_code" => "budget",
        "model_calls" => 2,
        "tool_calls" => 1,
        "tool_errors" => 0,
        "tool_cycles" => 1,
        "retries" => 1,
        "usage" => %{"total_tokens" => 12}
      })
      |> entry(:message, %{"role" => long})

    document = encode(config, %{"agent_id" => @agent, "session" => Session.encode(session)})
    expect(Store, :read, 4, fn _store, @head -> {:ok, document, @token} end)

    assert {:ok, ^session} = SessionStore.get(@id)

    assert {:ok,
            %{
              agent_id: @agent,
              room_id: "room_review",
              previous_id: "old",
              checkpoint_head_bytes: bytes,
              entries: [model, tool, outcome, message]
            }} = SessionStore.trace(@agent, @id)

    assert bytes == byte_size(document)

    assert %{
             kind: "ai_model_attempt",
             name: "vendor:model",
             turn_id: "turn",
             duration_ms: 22,
             details: %{
               request_id: "req",
               model_attempt_id: "attempt",
               call: 2,
               attempt: 1,
               started_at_ms: 101,
               finish_reason: "stop",
               category: "provider",
               retryable: "Yes",
               accepted_output: "No",
               input_tokens: 10,
               output_tokens: nil,
               total_tokens: 12
             }
           } = model

    assert %{
             duration_ms: 5,
             status: "ok",
             details: %{
               call_id: "lua-1",
               round: 2,
               started_at_ms: 124,
               effects: 1,
               review: "approved"
             }
           } = tool

    refute Map.has_key?(tool, :payload)

    assert outcome.details == %{
             reason_code: "budget",
             model_calls: 2,
             action_calls: 1,
             action_errors: 0,
             tool_cycles: 1,
             retries: 1,
             total_tokens: 12
           }

    assert %{name: nil, duration_ms: nil, details: %{}} = message

    assert {:ok, %{"output" => %{"text" => "private text"}}} =
             SessionStore.trace_payload(@agent, @id, tool.id)

    assert {:error, :session_not_found} = SessionStore.trace("different-agent", @id)
  end

  test "tool trace summaries accept text output and omit private result fields", %{config: config} do
    session =
      Session.new(id: @id)
      |> entry(:ai_tool_attempt, %{"output" => "private text"})
      |> entry(:ai_tool_attempt, %{
        "output" => %{
          "lua_calls" => [%{"name" => "lookup", "status" => "ok", "result" => "private"}]
        }
      })

    document = encode(config, %{"agent_id" => @agent, "session" => Session.encode(session)})
    expect(Store, :read, fn _store, @head -> {:ok, document, @token} end)
    assert {:ok, %{entries: [plain, lua]} = trace} = SessionStore.trace(@agent, @id)
    assert is_nil(plain.details.lua_operations)
    assert lua.details.lua_operations == "lookup (ok)"
    refute inspect(trace) =~ "private"
  end

  test "checks owner, closed state, caller history, and duplicate Turn before saving", %{
    config: config
  } do
    base = Session.new(id: @id)

    legacy = fn session ->
      encode(config, %{"agent_id" => @agent, "session" => Session.encode(session)})
    end

    for {agent, stored, expected} <- [
          {"different-agent", base, :session_agent_mismatch},
          {@agent, Session.close(base), :session_closed},
          {@agent, entry(base, :message, %{"text" => "Other history"}), :session_conflict}
        ] do
      expect(Store, :read, fn _store, @head -> {:ok, legacy.(stored), @token} end)
      assert {:error, ^expected} = SessionStore.prepare(agent, base, "turn")
    end

    expect(Store, :read, fn _store, @head -> {:ok, legacy.(base), @token} end)
    expect(Store, :read, fn _store, @block -> {:ok, "duplicate-turn", @token} end)
    assert {:error, :session_turn_conflict} = SessionStore.prepare(@agent, base, "turn")

    expect(Store, :read, fn _store, @head -> {:error, :timeout} end)
    assert {:error, {:session_read_failed, :timeout}} = SessionStore.prepare(@agent, base)
  end

  test "encodes a seeded closed Session and verifies the restored history hash", %{config: config} do
    base = Session.new(id: @id) |> entry(:message, %{"text" => "Restored"})
    expect(Store, :read, fn _store, @head -> {:error, :not_found} end)
    assert {:ok, write} = SessionStore.prepare(@agent, base)

    expect(Storage, :compare_and_swap_checkpoints, fn _store, writes ->
      assert [{@seed, :not_found, block}, {@head, :not_found, header}] = writes
      send(self(), {:saved, block, header})
      :ok
    end)

    assert :ok = SessionStore.close(write)
    assert_received {:saved, block, header}

    assert {:ok, %{last: :seed, session: %{"thread" => %{"entries" => []}}} = head} =
             Config.decode(config, header)

    expect(Store, :read, fn _store, @head -> {:ok, header, @token} end)
    expect(Store, :read, fn _store, @seed -> {:ok, block, @token} end)
    assert {:ok, %{status: :closed, thread: %{entries: entries}}} = SessionStore.get(@id)
    assert entries == base.thread.entries

    invalid = encode(config, %{head | history_hash: <<0::256>>})
    expect(Store, :read, fn _store, @head -> {:ok, invalid, @token} end)
    expect(Store, :read, fn _store, @seed -> {:ok, block, @token} end)
    assert {:error, :invalid_saved_session} = SessionStore.get(@id)

    expect(Store, :read, fn _store, @head -> {:ok, header, @token} end)
    expect(Store, :read, fn _store, @seed -> {:error, :not_found} end)
    assert {:error, :invalid_saved_session} = SessionStore.get(@id)
  end

  test "closes an existing Session without writing another history block", %{config: config} do
    base = Session.new(id: @id)

    saved =
      encode(config, %{
        agent_id: @agent,
        last: nil,
        session: Session.encode(base),
        history_hash: :crypto.hash(:sha256, :erlang.term_to_iovec([], [:deterministic]))
      })

    expect(Store, :read, fn _store, @head -> {:ok, saved, @token} end)

    expect(Storage, :compare_and_swap_checkpoints, fn _store, [{@head, @token, updated}] ->
      assert {:ok, %{last: nil, session: %{"id" => @id, "status" => "closed"}}} =
               Config.decode(config, updated)

      :ok
    end)

    assert :ok = Jidoka.Runtime.close_chat_session(@agent, base)

    expect(Store, :read, fn _store, @head -> {:ok, saved, @token} end)

    expect(Storage, :compare_and_swap_checkpoints, fn _store, [{@head, @token, _updated}] ->
      {:error, :disk_unavailable}
    end)

    assert {:error, {:session_write_failed, @id, :disk_unavailable}} =
             Jidoka.Runtime.close_chat_session(@agent, base)

    expect(Store, :read, fn _store, @head -> {:ok, saved, @token} end)
    expect(Store, :read, fn _store, @block -> {:error, :timeout} end)
    assert {:error, {:session_read_failed, :timeout}} = SessionStore.prepare(@agent, base, "turn")

    expect(Store, :read, fn _store, @head -> {:ok, saved, @token} end)
    assert {:error, :trace_payload_not_found} = SessionStore.trace_payload(@agent, @id, "absent")

    expect(Store, :read, fn _store, @head -> {:ok, "invalid checkpoint", @token} end)
    assert {:error, :invalid_saved_session} = SessionStore.get(@id)
    assert {:error, :invalid_session_id} = SessionStore.trace_payload(@agent, "", "absent")
  end

  test "rejects an append with no new entries before writing" do
    base = Session.new(id: @id)
    expect(Store, :read, fn _store, @head -> {:error, :not_found} end)
    assert {:ok, write} = SessionStore.prepare(@agent, base)

    reject(&Storage.compare_and_swap_checkpoints/2)
    assert {:error, :invalid_session_append} = SessionStore.append(write, "turn", base)
  end

  test "a conflicting head uses the Turn block to distinguish a replay from a replaced write" do
    base = Session.new(id: @id)
    next = entry(base, :message, %{"text" => "Result"})
    expect(Store, :read, fn _store, @head -> {:error, :not_found} end)
    assert {:ok, write} = SessionStore.prepare(@agent, base)

    for {comparison, outcome} <- [
          {:same, :ok},
          {:different, {:error, :session_turn_conflict}},
          {:missing, {:error, :session_conflict}}
        ] do
      expect(Storage, :compare_and_swap_checkpoints, fn _store, writes ->
        assert [{@block, :not_found, data}, {@head, :not_found, _header}] = writes
        send(self(), {:block, data})
        {:error, :conflict}
      end)

      expect(Store, :read, fn _store, @block ->
        assert_received {:block, data}

        case comparison do
          :same -> {:ok, data, @token}
          :different -> {:ok, "another result", @token}
          :missing -> {:error, :not_found}
        end
      end)

      assert SessionStore.append(write, "turn", next) == outcome
    end
  end

  test "returns only the specified Turn's Lua attempts and bounds the trace payload", %{
    config: config
  } do
    lua = %{
      "kind" => %{"type" => "atom", "value" => "ai_tool_attempt"},
      "refs" => %{"request_id" => "turn"},
      "payload" => %{
        "tool_name" => "run_lua",
        "tool_call_id" => "lua-1",
        "status" => "ok",
        "input" => %{"script" => String.duplicate("a", 4_100)},
        "output" => %{"text" => "result"},
        "duration_ms" => 9
      }
    }

    other = put_in(lua, ["refs", "request_id"], "another-turn")

    failure = %{
      lua
      | "payload" => %{
          "tool_name" => "run_lua",
          "tool_call_id" => "lua-2",
          "error" => %{"message" => "problem"}
        }
    }

    bytes = encode(config, %{entries: [lua, other, failure]})

    expect(Store, :read, fn _store, @block -> {:ok, bytes, @token} end)
    assert {:ok, [first, second]} = SessionStore.lua_calls(@id, "turn")
    assert %{id: "lua-1", status: :ok, output: "result", duration_ms: 9} = first
    assert byte_size(first.script) == 4_096
    assert %{id: "lua-2", status: :error, script: nil, error: "problem"} = second

    expect(Store, :read, fn _store, @block -> {:error, :not_found} end)
    assert {:ok, []} = SessionStore.lua_calls(@id, "turn")
    assert {:ok, []} = SessionStore.lua_calls(nil, "turn")

    expect(Store, :read, fn _store, @block -> {:error, :unavailable} end)
    assert {:error, :lua_calls_unavailable} = SessionStore.lua_calls(@id, "turn")
  end

  test "indexes only the Turn's visible messages and tool results from a committed block", %{
    config: config
  } do
    session =
      Session.new(id: @id)
      |> entry(:ai_message, %{"role" => "user", "content" => "prompt with private context"})
      |> entry(:ai_message, %{
        "role" => "assistant",
        "content" => [
          %{"type" => "text", "text" => "First"},
          %{"type" => "image", "data" => "ignored"},
          %{"type" => "text", "text" => "Second"}
        ]
      })
      |> entry(:message, %{"role" => "assistant", "text" => "Action reply"})
      |> entry(:ai_tool_attempt, %{"tool_name" => "lookup", "output" => %{"text" => "Result"}})
      |> entry(:ai_tool_attempt, %{"tool_name" => "lookup", "output" => "Plain result"})
      |> entry(:ai_tool_attempt, %{"tool_name" => "lookup", "output" => %{"count" => 1}})
      |> entry(:ai_tool_attempt, %{"tool_name" => "lookup", "error" => %{"message" => "Problem"}})
      |> entry(:ai_tool_attempt, %{"tool_name" => "lookup", "output" => ""})
      |> entry(:ai_model_attempt, %{"model" => "private metadata"})
      |> Session.append(%{
        kind: :message,
        payload: %{"role" => "assistant", "text" => "Other Turn"},
        refs: %{"request_id" => "other"}
      })

    document = Session.encode(session)
    header = encode(config, %{"agent_id" => @agent, "session" => document})
    block = encode(config, %{entries: document["thread"]["entries"]})
    turn = %{agent_id: @agent, session_id: @id, id: "turn"}
    trigger = "Visible prompt" <> <<0>>

    for version <- [:current, :legacy] do
      expect(Store, :read, fn _store, @head -> {:ok, header, @token} end)

      expect(Store, :read, fn _store, @block ->
        if version == :current, do: {:ok, block, @token}, else: {:error, :not_found}
      end)

      assert {:ok, rows} = SessionStore.history_entries(turn, trigger)

      assert Enum.sort_by(rows, & &1.sequence) |> Enum.map(&{&1.kind, &1.name, &1.body}) == [
               {"message", "user", "Visible prompt"},
               {"message", "assistant", "First\nSecond"},
               {"message", "assistant", "Action reply"},
               {"tool_result", "lookup", "Result"},
               {"tool_result", "lookup", "Plain result"},
               {"tool_result", "lookup", ~s|{"count":1}|},
               {"tool_result", "lookup", "Problem"}
             ]
    end

    expect(Store, :read, fn _store, @head -> {:ok, header, @token} end)

    assert {:error, :history_unavailable} =
             SessionStore.history_entries(%{turn | agent_id: "someone-else"}, trigger)
  end

  test "leaves corrupt or unreadable Turn history pending", %{config: config} do
    header =
      encode(config, %{"agent_id" => @agent, "session" => Session.encode(Session.new(id: @id))})

    invalid = encode(config, %{entries: [%{}]})
    turn = %{agent_id: @agent, session_id: @id, id: "turn"}

    for outcome <- [{:ok, invalid, @token}, {:error, :unavailable}, {:error, :not_found}] do
      expect(Store, :read, fn _store, @head -> {:ok, header, @token} end)
      expect(Store, :read, fn _store, @block -> outcome end)
      assert {:error, :history_unavailable} = SessionStore.history_entries(turn, "Prompt")
    end
  end

  defp entry(session, kind, payload) do
    Session.append(session, %{kind: kind, payload: payload, refs: %{"request_id" => "turn"}})
  end

  defp encode(config, value) do
    assert {:ok, bytes} = Config.encode(config, value)
    bytes
  end
end
