defmodule JidokaWeb.ChatPreviewRenderTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaWeb.ChatPreviewLive

  @moduletag :unit

  setup do
    {:ok, socket} = ChatPreviewLive.mount(%{}, %{}, %Phoenix.LiveView.Socket{})

    preview =
      (&ChatPreviewLive.render/1)
      |> render_component(
        Map.merge(socket.assigns, %{jidoka_prefix: "", flash: %{}, current_scope: nil})
      )
      |> LazyHTML.from_fragment()

    %{preview: preview}
  end

  test "renders the room and message examples", %{preview: preview} do
    for selector <- [
          "#chat-room-members li",
          "#preview-room-details summary",
          "#preview-search-form input[type=search]",
          "#preview-load-history",
          ".chat-date-divider",
          ".chat-room-event",
          "#preview-agent-message .chat-message-role",
          "#preview-agent-actions ul",
          "#preview-person-actions button",
          "#preview-read-message .chat-message-receipt",
          "#preview-failed-message button",
          "#preview-unread[role=separator]",
          "#preview-reply-context .chat-reply-context",
          "#preview-thread-link",
          "#preview-thread-message .chat-reaction",
          "#preview-latest .chat-typing",
          "#preview-new-messages"
        ] do
      assert has_element?(preview, selector), "missing preview element #{selector}"
    end
  end

  test "renders the rich message, evidence, activity, and request components", %{preview: preview} do
    for selector <- [
          "#preview-activity .chat-step-done",
          "#preview-analysis h2",
          "#preview-analysis table td",
          "#preview-analysis [data-chat-code] button",
          "#preview-analysis pre code",
          "#preview-inline-image img",
          "#preview-link-unfurl",
          "#preview-file summary",
          "#preview-file .chat-attachment-preview",
          "#preview-image-attachment summary img",
          "#preview-attachment-image img",
          "#preview-workspace-link",
          "#preview-sources li",
          "#preview-issues .chat-step-failed",
          "#preview-issues .chat-step-canceled",
          "#preview-action-card .chat-result-count",
          "#preview-permission .chat-request-facts",
          "#preview-decision-activity .chat-step-blocked",
          "#preview-decision-outcome"
        ] do
      assert has_element?(preview, selector), "missing preview element #{selector}"
    end
  end

  test "renders the seeded composer, thread, and workspace states", %{preview: preview} do
    for selector <- [
          "#preview-composer textarea",
          "#preview-compose-reply button",
          "#preview-add-menu button",
          "#preview-add-menu-agents li",
          "#preview-attachment-chips .chat-attachment-chip",
          "#preview-responding [aria-label='Stop response']",
          "#preview-streaming-message .chat-streaming-caret",
          "#preview-queue button",
          "#preview-stopped-message .chat-status-stopped",
          "#preview-edit-message .chat-status-edited",
          "#preview-sending-message .chat-message-receipt",
          "#preview-thread #preview-thread-root",
          "#preview-thread #preview-thread-reply",
          "#preview-thread #preview-thread-agent-reply",
          "#preview-thread-outcome button",
          "#preview-thread-composer textarea",
          "#preview-workspace .chat-workspace-icon"
        ] do
      assert has_element?(preview, selector), "missing preview element #{selector}"
    end

    refute has_element?(preview, "form[phx-submit]")
  end

  defp has_element?(document, selector),
    do: LazyHTML.attributes(LazyHTML.query(document, selector)) != []
end
