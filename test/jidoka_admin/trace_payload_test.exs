Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.TracePayloadTest do
  use ExUnit.Case, async: true

  import Mimic
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Jidoka.{Chat, Runtime}
  alias JidokaAdmin.TracePayload
  alias Phoenix.LiveView.Socket

  @endpoint JidokaWeb.Endpoint
  @moduletag :unit

  setup :verify_on_exit!

  test "loads the submitted Chat message and published reply on request" do
    for {stage, label} <- [submitted: "Submitted Chat message", published: "Published Chat reply"] do
      expect(Chat, :inspect_turn_message, fn "turn", ^stage ->
        {:ok, %{text: "Private #{stage} message"}}
      end)

      source = {:chat_message, "turn", stage}
      assert ["Chat message"] = texts(payload_document(source), "summary")
      assert {document, json} = load_payload(source)
      assert texts(document, "p") == [label]
      assert %{"text" => "Private " <> _} = json
      assert hd(texts(document, "pre")) == json["text"]
    end
  end

  test "shows model request messages in order and retains the full request JSON" do
    request = %{
      "context" => %{
        "messages" => [
          %{"role" => "system", "content" => "System instructions"},
          %{"role" => "assistant", "name" => "Operator", "content" => [%{"text" => "Answer"}]},
          %{"content" => [%{"text" => "First line"}, %{"image" => "data"}, %{"text" => "Last"}]},
          %{"role" => "tool", "content" => %{"binary" => "data"}}
        ],
        "tools" => [%{"name" => "search"}]
      },
      "options" => %{"temperature" => 0}
    }

    expect(Chat, :turn_model_request, fn "turn", "event" -> {:ok, request} end)

    {document, json} = load_payload({:model_request, "turn", "event"})

    assert texts(document, "summary") == ["Full model context", "View JSON"]

    assert texts(document, "p") == [
             "Messages in request order. JSON also includes tool calls, tool definitions, and generation settings.",
             "System",
             "Assistant · Operator",
             "Message"
           ]

    assert Enum.take(texts(document, "pre"), 3) == [
             "System instructions",
             "Answer",
             "First line\nLast"
           ]

    assert json == request
  end

  test "shows saved AI messages and projects only the allowed Action fields" do
    message = %{"role" => "assistant", "content" => "Saved response"}

    expect(Runtime, :session_trace_payload, fn "agent", "session", "message" -> {:ok, message} end)

    {document, json} = load_payload({:ai_message, "agent", "session", "message"})
    assert texts(document, "summary") == ["AI message content", "View JSON"]
    assert texts(document, "p") == ["Assistant"]
    assert hd(texts(document, "pre")) == "Saved response"
    assert json == message

    action = %{
      "input" => %{"query" => "fixture"},
      "output" => %{"items" => []},
      "status" => "ok",
      "tool_name" => "search",
      "tool_call_id" => "call-1"
    }

    expect(Runtime, :session_trace_payload, fn "agent", "session", "action" ->
      {:ok, Map.put(action, "private_metadata", "hidden")}
    end)

    {document, json} = load_payload({:action, "agent", "session", "action"})
    assert texts(document, "summary") == ["Action input and result"]
    assert json == action
  end

  test "shows only valid before and after context summaries" do
    snapshot = %{
      "type" => "jido.ai.context.snapshot",
      "version" => 1,
      "stage" => "prepared",
      "digest" => "digest",
      "shape" => %{"message_count" => 2},
      "captured_at_ms" => 20,
      "request" => %{"model" => "provider:model", "context" => %{"message_count" => 2}},
      "response" => %{"status" => "ok", "context" => %{"message_count" => 3}}
    }

    before =
      snapshot
      |> Map.put("metadata", %{"private" => "hidden"})
      |> Map.update!("request", &Map.put(&1, "options", %{"private" => "hidden"}))
      |> Map.update!("response", &Map.put(&1, "private", "hidden"))
      |> Jason.encode!()

    after_snapshot = snapshot |> Map.put("stage", "completed") |> Jason.encode!()

    expect(Runtime, :session_trace_payload, fn "agent", "session", "valid" ->
      {:ok,
       %{
         "context" => %{
           "before" => before,
           "after" => after_snapshot,
           "other" => after_snapshot
         }
       }}
    end)

    {document, summary} = load_payload({:model_summary, "agent", "session", "valid"})
    assert texts(document, "summary") == ["Saved context summary"]
    assert texts(document, "p") |> hd() =~ "records context counts and tools"

    expected = Map.drop(snapshot, ["type", "version"])
    assert summary == %{"before" => expected, "after" => %{expected | "stage" => "completed"}}
  end

  test "shows an unavailable message when no payload or valid saved summary exists" do
    expect(Chat, :inspect_turn_message, fn "turn", :submitted -> {:error, :message_not_found} end)

    expect(Runtime, :session_trace_payload, fn "agent", "session", "bad" ->
      {:ok, %{"context" => %{"before" => "bad JSON", "after" => "{}"}}}
    end)

    for source <- [
          {:chat_message, "turn", :submitted},
          {:model_summary, "agent", "session", "bad"}
        ] do
      document = load_document(source)

      assert texts(document, "#test-payload-missing") == [
               "This payload is unavailable in the saved records."
             ]

      assert texts(document, "pre") == []
    end
  end

  defp load_payload(source) do
    document = load_document(source)
    {document, document |> texts("pre") |> List.last() |> Jason.decode!()}
  end

  defp load_document(source) do
    {:ok, socket} = TracePayload.update(%{id: "test-payload", source: source}, %Socket{})
    assert texts(payload_document(source), "pre") == []
    {:noreply, socket} = TracePayload.handle_event("load", %{}, socket)
    payload_document(source, socket.assigns.payload)
  end

  defp payload_document(source, payload \\ nil) do
    TracePayload
    |> render_component(id: "test-payload", source: source, payload: payload)
    |> LazyHTML.from_fragment()
  end

  defp texts(document, selector) do
    document |> LazyHTML.query(selector) |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
