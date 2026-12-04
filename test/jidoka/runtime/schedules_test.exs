defmodule Jidoka.Runtime.SchedulesUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.{Accounts, Agents, Chat, Settings}
  alias Jidoka.Runtime.Schedules

  @owner "owner"
  @agent "reviewer"
  @key "runtime.agent-schedules"
  @schedule_id "review"
  @entry "reviewer/review"
  @room "room_review"
  @schedule %{"id" => @schedule_id, "cron" => "*/5 * * * *", "prompt" => "Review the queue."}
  @revision %{
    id: @agent,
    definition_version: 3,
    document: %{"name" => "Reviewer", "schedules" => [@schedule]}
  }
  @due 1_800_000_000

  test "displays the next occurrence only for a matching enabled declaration" do
    stale = %{id: "alternate", definition_version: 1, document: @revision.document}
    current = state()
    altered = Map.put(current, "fingerprint", "different")
    read(%{"alternate/review" => altered, @entry => current})
    expect(Agents, :list, fn -> {:ok, [@revision, stale]} end)

    assert {:ok, [disabled, enabled]} = Schedules.list(@owner)
    assert %{id: "alternate/review", enabled?: false, next_due: nil, last_turn_id: nil} = disabled
    assert %{id: @entry, enabled?: true, next_due: time, agent_name: "Reviewer"} = enabled
    assert DateTime.to_unix(time) == @due
  end

  test "enabling requires the current definition and an open Chat" do
    expect(Settings, :get_for_user, 4, fn @owner, @key -> {:error, :setting_not_found} end)
    expect(Agents, :get, 4, fn @agent -> {:ok, @revision} end)
    assert {:error, :schedule_changed} = Schedules.set(@owner, @agent, @schedule_id, true, 2)
    assert {:error, :schedule_not_found} = Schedules.set(@owner, @agent, "missing", true, 3)

    expect(Chat, :start_conversation, fn @owner, @agent, nil ->
      {:ok, %{id: @room, status: :closed}}
    end)

    assert {:error, :room_not_found} = Schedules.set(@owner, @agent, @schedule_id, true, 3)

    expect(Chat, :start_conversation, fn @owner, @agent, nil ->
      {:ok, %{id: @room, status: :open}}
    end)

    save(fn %{@entry => entry} ->
      assert entry["agent_id"] == @agent
      assert entry["schedule_id"] == @schedule_id
      assert entry["room_id"] == @room
      assert entry["fingerprint"] == state()["fingerprint"]
      assert is_binary(entry["generation"])
      assert rem(entry["next_due"], 300) == 0
      :ok
    end)

    assert :ok = Schedules.set(@owner, @agent, @schedule_id, true, 3)
    assert {:error, :invalid_schedule} = Schedules.set(@owner, @agent, @schedule_id, "yes", 3)
  end

  test "re-enabling preserves the generation and disabling preserves delivery history" do
    active = Map.put(state(), "last_turn_id", "reply_prior")
    read(%{@entry => active})
    expect(Agents, :get, fn @agent -> {:ok, @revision} end)

    expect(Chat, :start_conversation, fn @owner, @agent, nil ->
      {:ok, %{id: @room, status: :open}}
    end)

    reject(&Settings.put_for_user/4)
    assert :ok = Schedules.set(@owner, @agent, @schedule_id, true, 3)
  end

  test "disabling clears delivery work while retaining a prior Turn ID" do
    for {entry, expected} <- [
          {state(), %{}},
          {Map.merge(state(), %{
             "pending" => true,
             "failure" => "room_unavailable",
             "last_turn_id" => "reply_prior"
           }), :keep_turn}
        ] do
      read(%{@entry => entry})

      save(fn entries ->
        case expected do
          :keep_turn ->
            assert %{@entry => kept} = entries
            assert kept["last_turn_id"] == "reply_prior"
            assert Map.take(kept, ~w(pending failure next_due)) == %{}

          %{} ->
            assert entries == expected
        end

        :ok
      end)

      assert :ok = Schedules.set(@owner, @agent, @schedule_id, false, 3)
    end
  end

  test "persists a pending handoff before sending it and advances from the current time" do
    entry = state()
    scan(entry)
    expect(Chat, :reply_work, fn {:open?, @room, @agent} -> {:ok, false} end)

    save(fn %{@entry => saved} ->
      assert saved == Map.put(entry, "pending", true)
      send(self(), :pending_saved)
      :ok
    end)

    expect(Chat, :scheduled_prompt, fn @owner,
                                       @room,
                                       @agent,
                                       "Review the queue.",
                                       "generation:1800000000" ->
      assert_received :pending_saved
      {:ok, "reply_scheduled"}
    end)

    save(fn %{@entry => saved} ->
      assert saved ==
               Map.merge(entry, %{"next_due" => @due + 300, "last_turn_id" => "reply_scheduled"})

      :ok
    end)

    assert :ok = Schedules.run_due(@due, @due - 1)
  end

  test "a pending handoff retries the same occurrence and retains a room failure" do
    pending = Map.put(state(), "pending", true)
    scan(pending)
    reject(&Chat.reply_work/1)

    expect(Chat, :scheduled_prompt, fn @owner,
                                       @room,
                                       @agent,
                                       "Review the queue.",
                                       "generation:1800000000" ->
      {:error, :room_not_found}
    end)

    save(fn %{@entry => saved} ->
      assert saved == Map.put(pending, "failure", "room_unavailable")
      :ok
    end)

    assert :ok = Schedules.run_due(@due + 90, @due + 90)
  end

  test "busy and missed occurrences advance without sending a prompt" do
    for {busy, now, started} <- [{true, @due, @due - 1}, {false, @due + 31, @due - 1}] do
      entry = state()
      scan(entry)
      expect(Chat, :reply_work, fn {:open?, @room, @agent} -> {:ok, busy} end)

      save(fn %{@entry => saved} ->
        assert saved == %{entry | "next_due" => @due + 300}
        :ok
      end)

      assert :ok = Schedules.run_due(now, started)
    end
  end

  test "removes a changed schedule and reports an unavailable owner lookup" do
    entry = Map.put(state(), "fingerprint", "obsolete")
    scan(entry)
    read(%{@entry => entry})

    save(fn entries ->
      assert entries == %{}
      :ok
    end)

    assert :ok = Schedules.run_due(@due, @due - 1)

    expect(Accounts, :owner, fn -> {:ok, nil} end)
    assert :ok = Schedules.run_due(@due, @due - 1)

    expect(Accounts, :owner, fn -> {:error, :accounts_unavailable} end)
    assert {:error, :accounts_unavailable} = Schedules.run_due(@due, @due - 1)
  end

  defp read(value), do: expect(Settings, :get_for_user, fn @owner, @key -> {:ok, value} end)

  defp save(check) do
    expect(Settings, :put_for_user, fn @owner, @key, value, [updated_by: @owner] ->
      check.(value)
    end)
  end

  defp scan(entry) do
    expect(Accounts, :owner, fn -> {:ok, %{id: @owner}} end)
    read(%{@entry => entry})
    read(%{@entry => entry})
    expect(Agents, :get, fn @agent -> {:ok, @revision} end)
  end

  defp state do
    fingerprint =
      :crypto.hash(:sha256, :erlang.term_to_binary(@schedule, [:deterministic]))
      |> Base.encode64()

    %{
      "agent_id" => @agent,
      "schedule_id" => @schedule_id,
      "room_id" => @room,
      "fingerprint" => fingerprint,
      "generation" => "generation",
      "next_due" => @due
    }
  end
end
