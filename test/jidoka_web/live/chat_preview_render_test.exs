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
          ".jidoka-chat-divider",
          "[data-room-event]",
          "#preview-agent-message .jidoka-chat-message__role",
          "#preview-agent-actions [role=menu] [role=menuitem]",
          "#preview-person-actions button",
          "#preview-read-message [data-receipt]",
          "#preview-failed-message button",
          "#preview-unread[role=separator]",
          "#preview-reply-context [data-reply-context]",
          "#preview-thread-link",
          "#preview-thread-message .jidoka-chat-reactions",
          "#preview-latest .jidoka-chat-activity",
          "#preview-new-messages"
        ] do
      selector
    end
    |> Enum.reject(&has_element?(preview, &1))
    |> then(&assert(&1 == [], "missing preview elements #{inspect(&1)}"))
  end

  test "renders the rich message, evidence, activity, and request components", %{preview: preview} do
    for selector <- [
          "#preview-activity [data-state=complete]",
          "#preview-analysis h2",
          "#preview-analysis table td",
          "#preview-analysis [data-chat-code] button",
          "#preview-analysis pre code",
          "#preview-inline-image img",
          "#preview-link-unfurl",
          "#preview-file summary",
          "#preview-file [data-attachment-preview]",
          "#preview-image-attachment summary img",
          "#preview-attachment-image img",
          "#preview-workspace-link",
          "#preview-sources li",
          "#preview-issues [data-state=failed]",
          "#preview-issues [data-state=incomplete]",
          "#preview-action-card [data-result-count]",
          "#preview-permission [data-request-facts]",
          "#preview-decision-activity [data-state=warning]",
          "#preview-decision-outcome"
        ] do
      selector
    end
    |> Enum.reject(&has_element?(preview, &1))
    |> then(&assert(&1 == [], "missing preview elements #{inspect(&1)}"))
  end

  test "renders the seeded composer, thread, and workspace states", %{preview: preview} do
    for selector <- [
          "#preview-composer textarea",
          "#preview-compose-reply button",
          "#preview-add-menu button",
          "#preview-add-menu [role=menu] [role=menu]",
          "#preview-attachment-chips .jidoka-chat-draft li",
          "#preview-responding [aria-label='Stop response']",
          "#preview-streaming-message[data-state=streaming]",
          "#preview-queue button",
          "#preview-stopped-message[data-message-state=stopped]",
          "#preview-edit-message[data-state=edited]",
          "#preview-sending-message [data-receipt]",
          "#preview-thread #preview-thread-root",
          "#preview-thread #preview-thread-reply",
          "#preview-thread #preview-thread-agent-reply",
          "#preview-thread-outcome button",
          "#preview-thread-composer textarea",
          "#preview-workspace .chat-workspace-icon"
        ] do
      selector
    end
    |> Enum.reject(&has_element?(preview, &1))
    |> then(&assert(&1 == [], "missing preview elements #{inspect(&1)}"))

    refute has_element?(preview, "form[phx-submit]")
  end

  defp has_element?(document, selector),
    do: LazyHTML.attributes(LazyHTML.query(document, selector)) != []
end
