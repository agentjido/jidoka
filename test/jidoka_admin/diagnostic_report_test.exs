Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.DiagnosticReportTest do
  use ExUnit.Case, async: true

  import Mimic

  alias Jidoka.{Agents, Chat, Runtime, Storage, System}
  alias JidokaAdmin.DiagnosticReport

  @moduletag :unit

  setup :verify_on_exit!

  setup do
    expect(Runtime, :configuration_status, fn ->
      %{
        enabled?: true,
        runtime_running?: false,
        reply_worker_running?: true,
        namespace: "private"
      }
    end)

    expect(System, :upgrade_status, fn -> %{installed: "2.0.0", update: %{version: "3.0.0"}} end)
    expect(Storage, :target, fn -> :desktop end)
    :ok
  end

  test "reports versions, service flags and counts without a Turn" do
    expect(Agents, :definition_counts, fn -> {:ok, %{agent_count: 2, revision_count: 5}} end)
    expect(Chat, :reply_work_counts, fn -> {:ok, [pending: 1, done: 3]} end)
    reject(&Chat.inspect_reply_work/1)

    report = DiagnosticReport.build(nil)

    assert report == %{
             generated_at: report.generated_at,
             schema_version: 1,
             version: "2.0.0",
             otp_release: List.to_string(:erlang.system_info(:otp_release)),
             storage_target: :desktop,
             runtime: %{enabled?: true, runtime_running?: false, reply_worker_running?: true},
             definitions: %{agent_count: 2, revision_count: 5},
             reply_queue: %{pending: 1, done: 3},
             trace: nil
           }

    assert {:ok, _, 0} = DateTime.from_iso8601(report.generated_at)
  end

  test "limits the export to the first 100 events and allowlisted metadata" do
    expect(Agents, :definition_counts, fn -> {:ok, %{agent_count: 1}} end)
    expect(Chat, :reply_work_counts, fn -> {:ok, [done: 1]} end)

    expect(Chat, :inspect_reply_work, fn {:id, "private-turn"} ->
      {:ok,
       [
         %{
           id: "private-turn",
           status: "done",
           failure: nil,
           queued_at: 1,
           trigger_author: "private-owner",
           agent_id: "private-agent",
           session_id: "private-session"
         }
       ]}
    end)

    expect(Runtime, :session_trace, fn "private-agent", "private-session" ->
      {:error, :session_not_found}
    end)

    expect(Chat, :reply_publication_time, fn "private-turn" -> nil end)

    expect(Chat, :turn_events, fn "private-turn" ->
      {:ok, Enum.map(2..101, &saved_event/1)}
    end)

    assert %{trace: %{state: :completed, events_truncated: true, events: events} = trace} =
             DiagnosticReport.build("private-turn")

    assert map_size(trace) == 3
    assert Enum.map(events, & &1.at) == Enum.to_list(1..100)

    assert Enum.at(events, 1) == %{
             at: 2,
             stage: "model_finished",
             source: "Saved Turn",
             status: :ok,
             duration_ms: 30,
             details: %{
               call: 1,
               attempt: 2,
               round: 3,
               effects: 4,
               input_tokens: 10,
               output_tokens: 20,
               total_tokens: 30
             }
           }

    refute Jason.encode!(trace) =~ "private-"
  end

  test "returns unavailable for a missing Turn and nil for unreadable counts" do
    expect(Agents, :definition_counts, fn -> {:error, :database_unavailable} end)
    expect(Chat, :reply_work_counts, fn -> {:error, :database_unavailable} end)
    expect(Chat, :inspect_reply_work, fn {:id, "missing-turn"} -> {:ok, []} end)
    reject(&Chat.turn_events/1)

    assert %{definitions: nil, reply_queue: nil, trace: %{state: :unavailable}} =
             DiagnosticReport.build("missing-turn")
  end

  defp saved_event(at) do
    %{
      id: "private-event-#{at}",
      at: at,
      stage: "model_finished",
      details: %{
        name: "private-model",
        status: :ok,
        duration_ms: 30,
        call: 1,
        attempt: 2,
        round: 3,
        effects: 4,
        input_tokens: 10,
        output_tokens: 20,
        total_tokens: 30,
        request_id: "private-request",
        prompt: "private-prompt"
      }
    }
  end
end
