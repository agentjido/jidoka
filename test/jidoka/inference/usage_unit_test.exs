defmodule Jidoka.Inference.UsageUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import ExUnit.CaptureLog

  alias Jidoka.Inference
  alias Jidoka.Inference.{Client, Usage}
  alias Jidoka.Inference.Usage.{Domain, Request, StreamTracker}
  alias Jidoka.Storage

  @moduletag :unit
  @model "openai:gpt-5-mini"

  test "correlates lazy stream results without recording a request before it finishes" do
    test_pid = self()
    model = %LLMDB.Model{provider: :openai, id: "gpt-5-mini"}

    response = %ReqLLM.StreamResponse{
      stream: Stream.map(["done"], & &1),
      metadata_handle: nil,
      model: model,
      context: ReqLLM.Context.new([]),
      cancel: fn -> :ok end
    }

    expect(ReqLLM, :stream_text, fn @model, "hello", opts ->
      assert opts[:telemetry].extra_metadata.client == :cli
      send(test_pid, {:observed, opts[:telemetry].extra_metadata})
      {:ok, response}
    end)

    stub(Ash, :create, fn Request, attrs, opts ->
      assert opts[:domain] == Domain
      assert opts[:action] == :record
      send(test_pid, {:usage_write, attrs})
      {:ok, %Request{}}
    end)

    assert {:ok, ^response} =
             Client.stream_text(@model, "hello",
               telemetry: %{"extra_metadata" => %{client: :cli}}
             )

    assert_received {:observed, %{jidoka_inference_usage: {id, :stream_text}} = extra}
    refute_received {:usage_write, _attrs}

    measurements = %{duration: System.convert_time_unit(100, :microsecond, :native)}
    metadata = %{mode: :stream, model: model, extra_metadata: extra}

    for {event, details, status} <- [
          {:stop, %{usage: %{input_tokens: 4, output_tokens: 2, total_cost: 0.01}}, :ok},
          {:stop, %{finish_reason: :cancelled}, :cancelled},
          {:exception, %{}, :error}
        ] do
      assert :ok =
               StreamTracker.handle_event(
                 [:req_llm, :request, event],
                 measurements,
                 Map.merge(metadata, details),
                 nil
               )

      assert_received {:usage_write,
                       %{
                         id: ^id,
                         operation: "stream_text",
                         model: @model,
                         status: ^status,
                         duration_us: 100
                       } = attrs}

      if status == :ok do
        assert %{total_tokens: 6, total_cost: 0.01} = attrs
      else
        refute Map.has_key?(attrs, :total_tokens)
      end
    end

    assert :ok =
             StreamTracker.handle_event([:req_llm, :request, :stop], measurements, %{}, nil)

    refute_received {:usage_write, _attrs}
  end

  test "retains the original failure and optional telemetry config when a stream cannot start" do
    expect(ReqLLM, :stream_text, fn @model, "private input", opts ->
      assert %{jidoka_inference_usage: {id, :stream_text}} = opts[:telemetry].extra_metadata
      assert {:ok, ^id} = Ecto.UUID.cast(id)
      {:error, :stream_failed}
    end)

    expect(Ash, :create, fn Request, attrs, _opts ->
      assert %{operation: "stream_text", status: :error, model: @model} = attrs
      refute inspect(attrs) =~ "private input"
      exit(:storage_unavailable)
    end)

    assert capture_log(fn ->
             assert Client.stream_text(@model, "private input", telemetry: false) ==
                      {:error, :stream_failed}
           end) =~ "Could not record inference usage"
  end

  test "preserves usage normalization and the resolved provider in storage" do
    expect(ReqLLM, :generate_text, fn @model, "hello", _opts ->
      {:ok,
       %{
         call_metadata: %{
           model: "gpt-5-mini",
           provider: :openai,
           usage: %{"input_tokens" => 2, "output_tokens" => 1, "total_cost" => -1}
         }
       }}
    end)

    expect(Ash, :create, fn Request, attrs, opts ->
      assert %{
               status: :ok,
               input_tokens: 2,
               output_tokens: 1,
               total_tokens: 3,
               provider: "openai",
               model: @model
             } = attrs

      refute Map.has_key?(attrs, :total_cost)
      refute opts[:authorize?]
      {:ok, %Request{}}
    end)

    assert {:ok, %{call_metadata: %{model: "gpt-5-mini"}}} =
             Client.generate_text(@model, "hello", [])
  end

  test "normalizes model references from request options and provider responses" do
    for {model, result, identity} <- [
          {{"openai", "gpt-5-mini"}, {:ok, :value}, @model},
          {{:openai, [id: "gpt-5-mini"]}, {:ok, :value}, @model},
          {%{"provider" => "openai", "id" => "gpt-5-mini"}, {:ok, :value}, @model},
          {"invalid-reference", {:ok, :value}, nil},
          {:unknown, {:ok, :value}, nil},
          {"openai:alias", {:ok, response(@model)}, @model},
          {@model, {:ok, response("invalid-reference")}, @model}
        ] do
      expect(Ash, :create, fn Request, attrs, _opts ->
        assert attrs.model == identity
        assert attrs.provider == if(identity, do: "openai", else: nil)
        assert attrs.status == :ok
        {:ok, %Request{}}
      end)

      assert Usage.observe(:evaluate, model, fn -> result end) == result
    end
  end

  test "uses a bounded read and maps usage storage failures" do
    expect(Ash, :read, fn query, opts ->
      assert query.resource == Request
      assert query.limit == 3
      assert query.sort == [inserted_at: :desc, id: :desc]
      assert opts[:domain] == Domain
      {:ok, [%{id: "request", model: @model, private_data: "discard me"}]}
    end)

    assert Inference.list_usage(3) == {:ok, [%{id: "request", model: @model}]}
    assert Inference.list_usage(251) == {:error, :invalid_limit}

    expect(Ash, :read, fn _query, _opts -> {:error, :db_down} end)
    assert Inference.list_usage() == {:error, :usage_storage_error}

    repo = Storage.repo()
    since = ~U[2026-12-01 00:00:00Z]
    until = ~U[2026-12-02 00:00:00Z]
    rows = [%{provider: "openai", model: @model, requests: 1, tokens: 6}]

    expect(repo, :all, fn query ->
      assert query.limit.expr == 101
      assert [%{params: [{^since, _}, {^until, _}]}] = query.wheres
      rows
    end)

    assert Inference.usage_trends(since, until) == {:ok, rows}

    expect(repo, :all, fn _query -> raise DBConnection.ConnectionError, "internal details" end)
    assert Inference.usage_trends(since, until) == {:error, :usage_storage_error}
  end

  defp response(model) do
    %ReqLLM.Response{
      id: "response-fixture",
      model: model,
      context: nil,
      finish_reason: :stop,
      message: ReqLLM.Context.assistant("private fixture"),
      usage: %{input_tokens: 1}
    }
  end
end
