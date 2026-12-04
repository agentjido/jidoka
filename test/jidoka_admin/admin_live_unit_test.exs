Code.require_file("unit_mocks_test.exs", __DIR__)

defmodule JidokaAdmin.AdminLiveUnitTest do
  use ExUnit.Case, async: true

  import Mimic
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Jidoka.{Agents, Onboarding, Runtime, Storage, System}
  alias JidokaAdmin.AdminLive
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @endpoint JidokaWeb.Endpoint
  @moduletag :unit

  setup :verify_on_exit!

  test "refreshes Overview from service status and shows storage errors" do
    stub(Runtime, :configuration_status, fn ->
      %{runtime_running?: true, reply_worker_running?: false}
    end)

    stub(System, :upgrade_status, fn -> %{status: :available} end)
    stub(Storage, :target, fn -> :desktop end)
    stub(Agents, :definition_counts, fn -> {:ok, %{agent_count: 2, revision_count: 3}} end)

    expect(Onboarding, :status, fn nil -> {:ok, %{completed?: true}} end)
    {:ok, socket} = AdminLive.mount(%{}, %{}, socket(:index))
    {:noreply, socket} = AdminLive.handle_params(%{}, "/admin", socket)
    document = document(socket)
    assert text(document, "#admin-running-system a[href='/admin/accounts']") =~ "Complete"
    assert text(document, "#admin-running-system a[href='/admin/runtime']") =~ "Running"
    assert text(document, "#admin-storage a[href='/admin/agents']") =~ "Saved Agents"

    expect(Onboarding, :status, fn nil -> {:error, :database_unavailable} end)
    expect(Agents, :definition_counts, fn -> {:error, :database_unavailable} end)
    {:noreply, socket} = AdminLive.handle_event("refresh", %{}, socket)

    assert text(document(socket), "#admin-running-system a[href='/admin/accounts']") =~
             "Unavailable"

    assert text(document(socket), "#admin-storage-status") =~ "Definition storage is unavailable."
  end

  test "selects the most recent Operator Session and makes a selected older ID available" do
    operator_state()

    expect(Jidoka, :recent_operator_sessions, 2, fn -> {:ok, [%{id: "session-latest", at: 0}]} end)

    expect(Jidoka, :operator_session_trace, fn "session-latest" ->
      {:ok,
       %{
         id: "session-latest",
         thread_id: "thread",
         room_id: "room",
         status: :completed,
         updated_at: 0,
         previous_id: "older",
         entries: [
           %{
             id: "entry",
             seq: 1,
             kind: "ai_message",
             at: 0,
             name: "assistant",
             status: "ok",
             duration_ms: 5,
             turn_id: "turn-1"
           }
         ]
       }}
    end)

    expect(Jidoka, :operator_session_trace, fn "older" -> {:error, :session_not_found} end)
    {:ok, socket} = AdminLive.mount(%{}, %{}, socket(:operator))
    {:noreply, socket} = AdminLive.handle_params(%{}, "/admin/operator", socket)
    document = document(socket)

    assert text(
             document,
             "#admin-operator-session-details a[href='/admin/operator?session=older']"
           ) == "older"

    assert text(document, "#admin-operator-trace-entries tr") =~ "Message"

    {:noreply, patched} =
      AdminLive.handle_event("select-session", %{"session" => %{"id" => "older"}}, socket)

    assert {:live, :patch, %{to: "/admin/operator?session=older"}} = patched.redirected

    {:noreply, socket} =
      AdminLive.handle_params(%{"session" => "older"}, "/admin/operator", socket)

    assert text(document(socket), "#admin-operator-session-select option[value='older']") ==
             "Selected session"
  end

  test "uses the saved versions for Operator actions and renders conflicts and active Turns" do
    operator_state()
    stub(Jidoka, :recent_operator_sessions, fn -> {:error, :unavailable} end)

    {:ok, socket} = AdminLive.mount(%{}, %{}, socket(:operator))

    {:noreply, socket} =
      AdminLive.handle_params(
        %{"session" => String.duplicate("x", 256)},
        "/admin/operator",
        socket
      )

    assert text(document(socket), "#admin-sessions-unavailable") =~ "unavailable"

    expect(Jidoka, :activate_operator, fn 2 -> {:error, :chat_turn_in_progress} end)
    {:noreply, socket} = AdminLive.handle_event("activate-operator", %{}, socket)
    assert text(document(socket), "#admin-flash-error") =~ "A chat turn is in progress."

    expect(Jidoka, :reset_operator, fn 7 -> {:error, {:agent_stream_conflict, 8}} end)
    {:noreply, socket} = AdminLive.handle_event("reset-operator", %{}, socket)
    assert text(document(socket), "#admin-flash-error") =~ "The saved revision changed."

    expect(Jidoka, :reset_operator, fn 7 -> {:ok, %{definition_version: 3}} end)
    {:noreply, socket} = AdminLive.handle_event("reset-operator", %{}, socket)
    assert text(document(socket), "#admin-flash-info") =~ "revision 3"

    expect(Jidoka, :activate_operator, fn 2 -> {:ok, %{definition_version: 2}} end)
    {:noreply, socket} = AdminLive.handle_event("activate-operator", %{}, socket)
    assert text(document(socket), "#admin-flash-info") =~ "Operator is active."

    assert {:noreply, ^socket} =
             AdminLive.handle_event("select-session", %{"session" => %{"id" => ""}}, socket)
  end

  defp operator_state do
    stub(Jidoka, :agent_runtime_status, fn "operator" ->
      {:ok, %{residency: :active, definition_version: 1, saved_definition_version: 2}}
    end)

    stub(Jidoka, :operator_version, fn ->
      base = %{definition_version: 1, model: "provider:model", reasoning_effort: nil}

      {:ok,
       %{
         base: base,
         saved: Map.merge(base, %{definition_version: 2, stream_version: 7}),
         at_base?: false
       }}
    end)
  end

  defp socket(action) do
    %Socket{
      assigns: %{__changed__: %{}, live_action: action, flash: %{}},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }
  end

  defp document(socket) do
    render_component(&AdminLive.render/1, socket.assigns) |> LazyHTML.from_fragment()
  end

  defp text(document, selector) do
    document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()
  end
end
