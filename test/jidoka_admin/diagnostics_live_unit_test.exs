Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.DiagnosticsLiveUnitTest do
  use ExUnit.Case, async: true

  import Mimic
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Jidoka.{Accounts, Agents, Chat, Runtime, Storage, System}
  alias JidokaAdmin.{DiagnosticDownload, DiagnosticsLive}
  alias JidokaWeb.Endpoint
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @endpoint Endpoint
  @moduletag :unit

  setup :verify_on_exit!

  test "switches trace subscriptions and shows only Turns for the selected room" do
    expect(Chat, :subscribe_turn_events, fn :recent -> :ok end)

    expect(Chat, :inspect_reply_work, fn {:room_id, "room"} ->
      {:ok, Enum.map(1..51, &work("turn-#{&1}"))}
    end)

    {:noreply, socket} =
      DiagnosticsLive.handle_params(
        %{"agent" => " ", "room" => " room "},
        "/admin/traces",
        socket(:traces, self())
      )

    document = document(socket)
    assert text(document, "#admin-turn-list") =~ "Showing the latest 50 matching Turns."
    assert document |> LazyHTML.query("#admin-turn-rows tr") |> Enum.count() == 50
    assert ["/admin/traces?turn=turn-1"] = attributes(document, "#turns-turn-1 a", "href")

    expect(Chat, :unsubscribe_turn_events, fn :recent -> :ok end)
    expect(Chat, :subscribe_turn_events, fn "missing" -> :ok end)
    expect(Chat, :inspect_reply_work, fn {:id, "missing"} -> {:ok, []} end)

    {:noreply, socket} =
      DiagnosticsLive.handle_params(%{"turn" => "missing"}, "/admin/traces", socket)

    assert text(document(socket), "#admin-trace-unavailable") =~ "Check the ID"

    assert {:noreply, ^socket} =
             DiagnosticsLive.handle_info({:chat_trace_changed, "other", :prepared}, socket)

    expect(Chat, :inspect_reply_work, fn {:id, "missing"} -> {:ok, [work("missing")]} end)
    expect(Chat, :turn_events, fn "missing" -> {:ok, []} end)
    expect(Chat, :reply_publication_time, fn "missing" -> nil end)
    expect(Runtime, :session_trace, fn "agent", "session" -> {:error, :session_not_found} end)

    {:noreply, socket} =
      DiagnosticsLive.handle_info({:chat_trace_changed, "missing", :prepared}, socket)

    assert text(document(socket), "#admin-turn-facts") =~ "missing"
  end

  test "refreshes recent traces and shows a list error after a storage failure" do
    expect(Chat, :inspect_reply_work, fn :recent -> {:ok, []} end)

    {:noreply, socket} =
      DiagnosticsLive.handle_params(
        %{"agent" => String.duplicate("x", 256)},
        "/admin/traces",
        socket(:traces)
      )

    assert text(document(socket), "#admin-turns-empty") == "No matching Turns."

    expect(Chat, :inspect_reply_work, fn :recent -> {:ok, [work("recent")]} end)
    {:noreply, socket} = DiagnosticsLive.handle_info(:chat_trace_changed, socket)
    assert text(document(socket), "#turns-recent") =~ "recent"

    expect(Chat, :inspect_reply_work, fn :recent -> {:error, :database_unavailable} end)
    {:noreply, socket} = DiagnosticsLive.handle_event("refresh", %{}, socket)
    assert text(document(socket), "#admin-turns-unavailable") == "The Turn list is unavailable."
  end

  test "renders model phases, call status and Action metadata while keeping payloads closed" do
    stub(Chat, :inspect_reply_work, fn {:id, "turn"} ->
      {:ok, [%{work("turn") | status: "prepared"}]}
    end)

    started = [
      event("prepared", 1),
      event("agent_ready", 1),
      event("submitted", 2),
      event("model_started", 10, %{model_attempt_id: "attempt-1", attempt_id: "trace-attempt"}),
      event("model_context_ready", 11, %{model_attempt_id: "attempt-1"}),
      event("model_request", 12, %{model_attempt_id: "attempt-1", name: "provider:model"}),
      event("model_snapshot_finished", 13, %{model_attempt_id: "attempt-1"}),
      event("model_provider_started", 14, %{request_id: "request", model_attempt_id: "attempt-1"}),
      event("model_provider_finished", 15, %{
        time_to_first_chunk_ms: 2,
        model_attempt_id: "attempt-1"
      }),
      event("model_finished", 16, %{model_attempt_id: "attempt-1", duration_ms: 6}),
      event("action_started", 17, %{call_id: "call"}),
      event("action_result", 18, %{call_id: "call", tool_cycles: 1, retries: 0}),
      event("action_finished", 19, %{call_id: "call"}),
      event("link_write", 20, %{
        call_id: "call",
        approval_id: "approval",
        link_request_id: "link-request"
      }),
      event("model_started", 25)
    ]

    expect(Chat, :turn_events, fn "turn" -> {:ok, started} end)
    stub(Chat, :reply_publication_time, fn "turn" -> nil end)

    stub(Runtime, :session_trace, fn "agent", "session" ->
      {:ok,
       %{
         id: "session",
         agent_id: "agent",
         entries: [
           entry("user", 1, "ai_message", "user"),
           entry("response", 2, "ai_message", "assistant"),
           entry("action", 3, "ai_tool_attempt", "search"),
           entry("tool", 4, "ai_message", "tool"),
           entry("outcome", 5, "ai_request_outcome", nil)
         ]
       }}
    end)

    reject(&Chat.inspect_turn_message/2)
    reject(&Chat.turn_model_request/2)
    reject(&Runtime.session_trace_payload/3)

    {:noreply, socket} =
      DiagnosticsLive.handle_params(%{"turn" => "turn"}, "/admin/traces", socket(:traces))

    document = document(socket)

    assert text(document, "[data-model-call='1'] summary") =~ "1 Action"
    assert text(document, "[data-model-call='1'] [data-call-duration]") == "6 ms"
    assert text(document, "[data-model-call='2'] summary") =~ "Model pending"

    assert ["/admin/traces?session=session"] =
             attributes(document, "#admin-turn-facts a[href*='session=']", "href")

    for {stage, title, source} <- [
          {"submitted", "Agent Signal submitted", "Jido Signal submission"},
          {"model_context_ready", "Model context prepared", "Jido model telemetry"},
          {"model_snapshot_finished", "Request snapshot capture", "Jidoka Inference snapshot"},
          {"model_provider_started", "Provider request started", "ReqLLM request telemetry"},
          {"model_provider_finished", "Provider request finished", "ReqLLM request telemetry"},
          {"action_started", "Action span started", "Jido telemetry"},
          {"action_finished", "Action span finished", "Jido telemetry"},
          {"action_result", "Action outcome", "Jido telemetry"},
          {"link_write", "Link write outcome", "Jidoka Link"}
        ] do
      assert text(document, "[data-stage='#{stage}']") =~ title
      assert text(document, "[data-stage='#{stage}']") =~ source
    end

    assert text(document, "[data-stage='model_provider_finished']") =~ "2 ms"
    assert text(document, "[data-stage='link_write'] dt") =~ "Approval ID"
    assert text(document, "[data-payload-kind='model_request'] summary") == "Full model context"
    assert LazyHTML.query(document, "[data-payload-kind] pre") |> Enum.empty?()

    finished =
      started ++
        [
          event("model_finished", 1_225, %{duration_ms: 1_200}),
          event("runtime_result", 1_226, %{activation_id: "activation"}),
          event("session_saved", 1_227)
        ]

    expect(Chat, :turn_events, fn "turn" -> {:ok, finished} end)
    expect(Chat, :inspect_reply_work, fn {:id, "turn"} -> {:ok, [work("turn")]} end)

    {:noreply, socket} =
      DiagnosticsLive.handle_info({:chat_trace_changed, "turn", :completed}, socket)

    document = document(socket)
    assert text(document, "#admin-turn-state") == "Completed"
    assert text(document, "[data-model-call='2'] summary") =~ "Model unavailable"
    assert text(document, "[data-model-call='2'] [data-call-duration]") == "1.2 s"
    assert text(document, "[data-stage='runtime_result']") =~ "Turn result received"
    assert text(document, "[data-stage='session_saved']") =~ "Turn Session saved"
  end

  test "opens a saved Session and links its entries back to the recorded Turn" do
    expect(Chat, :inspect_reply_work, fn {:session_id, "session"} -> {:ok, [work("turn")]} end)

    expect(Runtime, :session_trace, fn "session" ->
      {:ok,
       %{
         id: "session",
         agent_id: "agent",
         updated_at: 10,
         status: :complete,
         room_id: "room",
         previous_id: "previous",
         entries: [
           entry("attempt", 1, "ai_model_attempt", "provider:model"),
           entry("response", 2, "ai_message", "assistant"),
           entry("tool", 3, "ai_message", "tool"),
           entry("action", 4, "ai_tool_attempt", "search")
         ]
       }}
    end)

    {:noreply, socket} =
      DiagnosticsLive.handle_params(%{"session" => "session"}, "/admin/traces", socket(:traces))

    document = document(socket)

    assert text(document, "#admin-session-facts a[href='/admin/traces?session=previous']") ==
             "previous"

    assert text(document, "#admin-trace-events [data-stage='ai_model_attempt']") =~
             "Model attempt"

    assert text(document, "#trace_events-entry-response") =~ "AI response"
    assert text(document, "#trace_events-entry-tool") =~ "Action result"

    assert text(document, "#trace_events-entry-response a[href='/admin/traces?turn=turn']") ==
             "turn"

    assert text(document, "#trace_events-entry-attempt details summary") ==
             "Saved context summary"

    expect(Chat, :inspect_reply_work, fn {:session_id, "missing"} -> {:ok, []} end)
    expect(Runtime, :session_trace, fn "missing" -> {:error, :session_not_found} end)

    {:noreply, socket} =
      DiagnosticsLive.handle_params(%{"session" => "missing"}, "/admin/traces", socket)

    assert text(document(socket), "#admin-trace-unavailable") =~ "Check the ID"
  end

  test "trims a Find request and shows when no records match" do
    expect(Agents, :get, fn "missing" -> {:error, :agent_not_found} end)
    expect(Accounts, :owner, fn -> {:ok, nil} end)
    expect(Runtime, :session_trace, fn "missing" -> {:error, :session_not_found} end)
    expect(Chat, :inspect_reply_work, fn {:id, "missing"} -> {:ok, []} end)

    {:noreply, patched} =
      DiagnosticsLive.handle_event("find", %{"lookup" => %{"id" => " missing "}}, socket(:find))

    assert {:live, :patch, %{to: "/admin/find?id=missing"}} = patched.redirected

    {:noreply, socket} =
      DiagnosticsLive.handle_params(%{"id" => "missing"}, "/admin/find", socket(:find))

    assert text(document(socket), "#admin-find-empty") == "No readable record matches this ID."
  end

  test "shows empty, unavailable and denied grant states without exposing credential material" do
    stub(JidokaLink, :inspect_grant_operations, fn -> ["agents.get"] end)
    expect(JidokaLink, :inspect_managed_credentials, fn -> {:ok, []} end)
    session = socket(:access)

    {:noreply, socket} = DiagnosticsLive.handle_params(%{}, "/admin/access", session)
    assert text(document(socket), "#admin-access-empty") == "No managed Signal Link credentials."

    expect(JidokaLink, :inspect_managed_credentials, fn -> {:error, :unavailable} end)
    {:noreply, socket} = DiagnosticsLive.handle_params(%{}, "/admin/access", socket)

    assert text(document(socket), "#admin-access-unavailable") ==
             "Credential metadata is unavailable."

    stub(JidokaLink, :inspect_managed_credentials, fn ->
      {:ok, [%{id: "fixture", state: :active, label: "Link fixture", token: "private-token"}]}
    end)

    fields = %{"credential" => " fixture ", "operation" => "agents.get", "target" => ""}

    {:noreply, patched} =
      DiagnosticsLive.handle_event("inspect-grant", %{"grant" => fields}, session)

    assert {:live, :patch, %{to: "/admin/access?credential=fixture&operation=agents.get"}} =
             patched.redirected

    params = %{"credential" => "fixture", "operation" => "agents.get"}

    for {reason, message} <- [
          {:invalid_input, "Enter the target ID for this operation."},
          {:expired, "The credential expired."},
          {:binding_or_owner_inactive, "The binding or owner is inactive."}
        ] do
      expect(JidokaLink, :inspect_grant, fn "fixture", "agents.get", nil ->
        {:ok, %{allowed?: false, reason: reason, target: nil}}
      end)

      {:noreply, socket} = DiagnosticsLive.handle_params(params, "/admin/access", session)
      document = document(socket)
      assert text(document, "#admin-grant-result strong") == "Grant denies"
      assert text(document, "#admin-grant-result p") == message
      refute text(document, "#admin-access-inspector") =~ "private-token"
    end

    expect(JidokaLink, :inspect_grant, fn "fixture", "agents.get", nil ->
      {:error, :unavailable}
    end)

    {:noreply, socket} = DiagnosticsLive.handle_params(params, "/admin/access", session)

    assert text(document(socket), "#admin-grant-result") ==
             "The selected credential or grant is unavailable."
  end

  test "signs the displayed preview and returns its exact bytes in a non-cacheable attachment" do
    expect(Runtime, :configuration_status, fn ->
      %{enabled?: false, runtime_running?: false, reply_worker_running?: false}
    end)

    expect(System, :upgrade_status, fn -> %{installed: "1.0.0"} end)
    expect(Storage, :target, fn -> :desktop end)
    expect(Agents, :definition_counts, fn -> {:ok, %{agent_count: 0}} end)
    expect(Chat, :reply_work_counts, fn -> {:ok, %{}} end)
    expect(Chat, :inspect_reply_work, fn {:id, "missing"} -> {:ok, []} end)
    stub(Endpoint, :config, fn :secret_key_base -> String.duplicate("fixture-secret-", 5) end)

    session = socket(:diagnostics)

    {:noreply, patched} =
      DiagnosticsLive.handle_event("preview", %{"export" => %{"turn" => " missing "}}, session)

    assert {:live, :patch, %{to: "/admin/diagnostics?turn=missing"}} = patched.redirected

    {:noreply, socket} =
      DiagnosticsLive.handle_params(%{"turn" => "missing"}, "/admin/diagnostics", session)

    document = document(socket)

    preview = text(document, "#admin-report-json pre")
    assert %{"trace" => %{"state" => "unavailable"}} = Jason.decode!(preview)
    assert [token] = attributes(document, "#report_preview", "value")

    conn = Phoenix.ConnTest.build_conn() |> Plug.Conn.put_private(:phoenix_endpoint, Endpoint)
    downloaded = DiagnosticDownload.download(conn, %{"report" => %{"preview" => token}})
    assert downloaded.status == 200
    assert downloaded.resp_body == preview
    assert Plug.Conn.get_resp_header(downloaded, "cache-control") == ["no-store"]

    for params <- [%{"report" => %{"preview" => token <> "changed"}}, %{}] do
      rejected = DiagnosticDownload.download(conn, params)
      assert rejected.status == 400
      assert rejected.resp_body == "Refresh the diagnostic preview and try again."
    end
  end

  defp socket(action, transport \\ nil) do
    %Socket{
      endpoint: Endpoint,
      transport_pid: transport,
      assigns: %{__changed__: %{}, live_action: action, flash: %{}},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }
  end

  defp document(socket) do
    render_component(&DiagnosticsLive.render/1, socket.assigns) |> LazyHTML.from_fragment()
  end

  defp text(document, selector) do
    document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
  end

  defp attributes(document, selector, name) do
    document |> LazyHTML.query(selector) |> LazyHTML.attribute(name)
  end

  defp work(id) do
    %{
      id: id,
      status: "done",
      failure: nil,
      queued_at: 0,
      retry_after: 0,
      trigger_author: "human:owner",
      agent_id: "agent",
      room_id: "room",
      session_id: "session",
      trigger_id: "trigger"
    }
  end

  defp event(stage, at, details \\ %{}),
    do: %{id: to_string(at) <> "-" <> stage, at: at, stage: stage, details: details}

  defp entry(id, seq, kind, name) do
    %{
      id: id,
      seq: seq,
      at: seq + 2,
      turn_id: "turn",
      kind: kind,
      name: name,
      status: :ok,
      duration_ms: nil,
      details: %{}
    }
  end
end
