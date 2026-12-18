defmodule Jidoka.Runtime.Schedules do
  @moduledoc false

  use GenServer
  require Logger

  alias Jido.Plugin.Timer
  alias Jidoka.{Accounts, Agents, Chat, Settings}

  @key "runtime.agent-schedules"
  @poll_interval 5_000
  @late_seconds 30

  def start_link([]), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @impl true
  def init([]) do
    send(self(), :deliver)
    {:ok, System.system_time(:second)}
  end

  @impl true
  def handle_info(:deliver, started_at) do
    case run_due(System.system_time(:second), started_at) do
      :ok -> :ok
      {:error, reason} -> Logger.warning("Agent schedule scan failed: #{inspect(reason)}")
    end

    Process.send_after(self(), :deliver, @poll_interval)
    {:noreply, started_at}
  end

  def list(owner) do
    with {:ok, revisions} <- Agents.list(),
         {:ok, entries} <- entries(owner) do
      rows =
        for revision <- Enum.sort_by(revisions, & &1.id),
            schedule <- Agents.declared_schedules(revision.document) do
          state = entries[key(revision.id, schedule["id"])]
          current? = matches?(state, schedule)
          enabled? = current? and enabled?(state)

          %{
            id: key(revision.id, schedule["id"]),
            agent_id: revision.id,
            agent_name: revision.document["name"],
            definition_version: revision.definition_version,
            schedule: schedule,
            enabled?: enabled?,
            room_id: state["room_id"],
            next_due: if(enabled?, do: DateTime.from_unix!(state["next_due"])),
            failure: if(current?, do: state["failure"]),
            last_turn_id: if(current?, do: state["last_turn_id"])
          }
        end

      {:ok, rows}
    end
  end

  def set(owner, agent_id, schedule_id, enabled?, version)
      when is_binary(agent_id) and is_binary(schedule_id) and is_boolean(enabled?) do
    locked(owner, fn ->
      set_locked(owner, agent_id, schedule_id, enabled?, version)
    end)
  end

  def set(_owner, _agent_id, _schedule_id, _enabled, _version), do: {:error, :invalid_schedule}

  defp set_locked(owner, agent_id, schedule_id, enabled?, version) do
    with {:ok, entries} <- entries(owner) do
      key = key(agent_id, schedule_id)

      if enabled? do
        enable(owner, agent_id, schedule_id, version, key, entries)
      else
        disable(owner, key, entries)
      end
    end
  end

  defp enable(owner, agent_id, schedule_id, version, key, entries) do
    with {:ok, revision} <- Agents.get(agent_id),
         true <- revision.definition_version == version,
         {:ok, schedule} <- find_schedule(revision, schedule_id),
         {:ok, due} <- next_due(schedule, System.system_time(:second)),
         {:ok, %{status: :open} = room} <-
           Chat.start_conversation(owner, agent_id, nil) do
      prior = entries[key]

      if matches?(prior, schedule) and enabled?(prior) do
        :ok
      else
        entry = %{
          "agent_id" => agent_id,
          "schedule_id" => schedule_id,
          "room_id" => room.id,
          "fingerprint" => fingerprint(schedule),
          "generation" => Jido.Id.uuid7(),
          "next_due" => due,
          "last_turn_id" => if(matches?(prior, schedule), do: prior["last_turn_id"])
        }

        save(owner, Map.put(entries, key, entry))
      end
    else
      false -> {:error, :schedule_changed}
      {:ok, _closed_room} -> {:error, :room_not_found}
      {:error, _reason} = error -> error
    end
  end

  defp disable(owner, key, entries) do
    remaining =
      case entries[key] do
        %{"last_turn_id" => turn} = entry when is_binary(turn) ->
          Map.put(entries, key, Map.drop(entry, ~w(next_due pending failure)))

        _no_delivery ->
          Map.delete(entries, key)
      end

    save(owner, remaining)
  end

  @doc false
  def run_due(now, started_at) do
    with {:ok, %{id: owner}} <- Accounts.owner(),
         {:ok, entries} <- entries(owner) do
      for {key, entry} <- Enum.sort(entries), due?(entry, now) do
        deliver_locked(owner, key, now, started_at)
      end

      :ok
    else
      {:ok, nil} -> :ok
      {:error, _reason} = error -> error
    end
  end

  defp deliver_locked(owner, key, now, started_at) do
    case locked(owner, fn -> deliver_due(owner, key, now, started_at) end) do
      :ok -> :ok
      {:error, reason} -> Logger.warning("Agent schedule delivery failed: #{inspect(reason)}")
    end
  end

  defp deliver_due(owner, key, now, started_at) do
    with {:ok, entries} <- entries(owner),
         entry when is_map(entry) <- entries[key],
         true <- due?(entry, now),
         {:ok, revision} <- Agents.get(entry["agent_id"]),
         {:ok, schedule} <- find_schedule(revision, entry["schedule_id"]),
         true <- matches?(entry, schedule) || {:error, :schedule_changed} do
      process_due(owner, key, entries, entry, schedule, now, started_at)
    else
      absent when absent in [nil, false] ->
        :ok

      {:error, reason}
      when reason in [:agent_not_found, :schedule_not_found, :schedule_changed] ->
        with {:ok, entries} <- entries(owner), do: save(owner, Map.delete(entries, key))

      {:error, _reason} = error ->
        error
    end
  end

  defp process_due(owner, key, entries, %{"pending" => true} = entry, schedule, now, _started_at),
    do: queue_prompt(owner, key, entries, entry, schedule, now)

  defp process_due(owner, key, entries, entry, schedule, now, started_at) do
    with {:ok, busy?} <- Chat.reply_work({:open?, entry["room_id"], entry["agent_id"]}) do
      if busy? or entry["next_due"] < max(started_at, now - @late_seconds),
        do: advance(owner, key, entries, entry, schedule, now),
        else: begin_delivery(owner, key, entries, entry, schedule, now)
    end
  end

  defp begin_delivery(owner, key, entries, entry, schedule, now) do
    entry = Map.put(entry, "pending", true)

    with :ok <- save(owner, Map.put(entries, key, entry)),
         do: queue_prompt(owner, key, entries, entry, schedule, now)
  end

  defp queue_prompt(owner, key, entries, entry, schedule, now) do
    occurrence = entry["generation"] <> ":" <> Integer.to_string(entry["next_due"])

    case Chat.scheduled_prompt(
           owner,
           entry["room_id"],
           entry["agent_id"],
           schedule["prompt"],
           occurrence
         ) do
      {:ok, turn} ->
        advance(owner, key, entries, Map.put(entry, "last_turn_id", turn), schedule, now)

      {:error, :room_not_found} ->
        save(owner, Map.put(entries, key, Map.put(entry, "failure", "room_unavailable")))

      {:error, _reason} = error ->
        error
    end
  end

  defp advance(owner, key, entries, entry, schedule, now) do
    with {:ok, due} <- next_due(schedule, now) do
      next = entry |> Map.delete("pending") |> Map.put("next_due", due)
      save(owner, Map.put(entries, key, next))
    end
  end

  defp next_due(schedule, now) do
    with {:ok, time} <-
           Timer.next_occurrence(
             schedule["cron"],
             Map.get(schedule, "timezone", "Etc/UTC"),
             DateTime.from_unix!(now)
           ) do
      {:ok, DateTime.to_unix(time)}
    end
  end

  defp enabled?(entry), do: is_integer(entry["next_due"]) and is_nil(entry["failure"])

  defp due?(entry, now), do: enabled?(entry) and entry["next_due"] <= now

  defp find_schedule(revision, id) do
    case Enum.find(Agents.declared_schedules(revision.document), &(&1["id"] == id)) do
      nil -> {:error, :schedule_not_found}
      schedule -> {:ok, schedule}
    end
  end

  defp matches?(entry, schedule), do: entry["fingerprint"] == fingerprint(schedule)

  defp fingerprint(schedule),
    do:
      :crypto.hash(:sha256, :erlang.term_to_binary(schedule, [:deterministic])) |> Base.encode64()

  defp key(agent, schedule), do: agent <> "/" <> schedule

  defp entries(owner) do
    case Settings.get_for_user(owner, @key) do
      {:error, :setting_not_found} -> {:ok, %{}}
      result -> result
    end
  end

  defp save(owner, entries), do: Settings.put_for_user(owner, @key, entries, updated_by: owner)

  defp locked(owner, work) do
    case :global.trans({{__MODULE__, owner}, self()}, work) do
      :aborted -> {:error, :schedule_busy}
      result -> result
    end
  end
end
