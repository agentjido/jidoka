defmodule Jidoka.Runtime.TurnTraceUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureLog

  alias Jidoka.{Chat, Inference}
  alias Jidoka.Runtime.TurnTrace

  @moduletag :unit
  @turn "reply_review"
  @attempt "attempt-1"

  test "correlates model telemetry with its Turn and clears the request observer after failure" do
    time = System.convert_time_unit(42, :millisecond, :native)

    metadata = %{
      turn_id: @turn,
      model_attempt_id: @attempt,
      model: "openai:gpt-5-mini",
      attempt: 1
    }

    measurements = %{system_time: time, duration: time}

    for {phase, stage, state} <- [
          {:start, :model_started, nil},
          {:context_ready, :model_context_ready, nil},
          {:exception, :model_finished, :error}
        ] do
      expect(Chat, :record_turn_event, fn @turn, ^stage, details, nil, 42 ->
        assert details == %{
                 name: "openai:gpt-5-mini",
                 model_attempt_id: @attempt,
                 attempt: 1,
                 status: state,
                 duration_ms: 42
               }

        :ok
      end)

      if phase == :exception do
        expect(Inference, :observe_text_requests, fn nil -> :ok end)
      end

      TurnTrace.observe([:jido, :ai, :model, phase], measurements, metadata, nil)
    end
  end

  test "captures the prepared request in development without recording transport options" do
    previous = Application.fetch_env(:jidoka, :dev_routes)
    Application.put_env(:jidoka, :dev_routes, true)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:jidoka, :dev_routes, value)
        :error -> Application.delete_env(:jidoka, :dev_routes)
      end
    end)

    model = "openai:gpt-5-mini"
    messages = ReqLLM.Context.new([ReqLLM.Context.user("Review the release.")])

    expect(Chat, :record_turn_event, fn @turn, :model_started, details, nil, nil ->
      assert details.model_attempt_id == @attempt
      :ok
    end)

    expect(Inference, :observe_text_requests, fn observer ->
      assert is_function(observer, 3)
      send(self(), {:observer, observer})
      :ok
    end)

    assert :ok =
             TurnTrace.observe(
               [:jido, :ai, :model, :start],
               %{},
               %{turn_id: @turn, model_attempt_id: @attempt, model: model},
               nil
             )

    assert_received {:observer, request}

    expect(Chat, :record_turn_event, fn @turn, :model_request, details, json ->
      assert details == %{model_attempt_id: @attempt, name: model}
      decoded = Jason.decode!(json)

      assert %{
               "context" => %{"messages" => [%{"role" => "user", "content" => content}]},
               "options" => %{"max_tokens" => 120} = options
             } = decoded

      assert inspect(content) =~ "Review the release."
      refute Map.has_key?(options, "api_key")
      refute json =~ "transport-secret"
      :ok
    end)

    for status <- [:ok, :error, :ok] do
      expect(Chat, :record_turn_event, fn @turn, :model_snapshot_finished, details, nil, nil ->
        assert details.model_attempt_id == @attempt
        assert details.duration_ms >= 0
        assert details.status == status
        :ok
      end)
    end

    assert :ok = request.(model, messages, max_tokens: 120, api_key: "transport-secret")

    assert capture_log(fn -> request.(model, messages, :not_a_keyword_list) end) =~
             "Could not save the prepared model request"

    assert :ok = request.(model, "unprepared", [])
  end

  test "maps provider timing and error state into the same model attempt" do
    time = System.convert_time_unit(20, :millisecond, :native)

    metadata = %{
      request_id: "request",
      streaming: %{time_to_first_chunk: time},
      extra_metadata: %{jido_model_attempt: %{turn_id: @turn, model_attempt_id: @attempt}}
    }

    for {phase, stage, state} <- [
          {:start, :model_provider_started, nil},
          {:exception, :model_provider_finished, :error}
        ] do
      expect(Chat, :record_turn_event, fn @turn, ^stage, details, nil, 20 ->
        assert details == %{
                 duration_ms: 20,
                 model_attempt_id: @attempt,
                 request_id: "request",
                 status: state,
                 time_to_first_chunk_ms: 20
               }

        :ok
      end)

      assert :ok =
               TurnTrace.observe(
                 [:req_llm, :request, phase],
                 %{system_time: time, duration: time},
                 metadata,
                 nil
               )
    end
  end

  test "correlates action attempts, results, and approved Link writes" do
    metadata = %{
      turn_id: @turn,
      tool_name: "lookup",
      tool_call_id: "call",
      tool_round: 2,
      status: :ok,
      effects_count: 1
    }

    for {event, stage, expected} <- [
          {[:jido, :ai, :tool, :start], :action_started, %{call_id: "call", name: "lookup"}},
          {[:jido, :ai, :tool, :stop], :action_finished,
           %{call_id: "call", name: "lookup", status: :ok}},
          {[:jido, :ai, :tool, :result], :action_result,
           %{call_id: "call", duration_ms: 8, round: 2, effects: 1}},
          {[:jidoka, :link, :write, :result], :link_write,
           %{turn_id: @turn, tool_call_id: "call"}}
        ] do
      expect(Chat, :record_turn_event, fn @turn, ^stage, details, nil, nil ->
        assert Map.take(details, Map.keys(expected)) == expected
        :ok
      end)

      assert :ok = TurnTrace.observe(event, %{duration_ms: 8, effects_count: 1}, metadata, nil)
    end
  end

  test "ignores telemetry from other work and logs an unavailable trace store" do
    assert :ok = TurnTrace.observe([:jido, :ai, :tool, :start], %{}, %{turn_id: "other"}, nil)

    expect(Chat, :record_turn_event, fn @turn, :submitted, %{}, nil, nil ->
      {:error, :chat_storage_error}
    end)

    assert capture_log(fn -> TurnTrace.record(@turn, :submitted, %{}) end) =~
             "Could not save Turn trace stage submitted"
  end
end
