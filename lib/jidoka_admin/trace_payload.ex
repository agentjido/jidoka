defmodule JidokaAdmin.TracePayload do
  @moduledoc false
  use Phoenix.LiveComponent

  alias Jido.AI.Context.Snapshot
  alias Jidoka.{Chat, Runtime, UI}

  @impl true
  def update(assigns, socket) do
    {:ok, socket |> assign(assigns) |> assign_new(:payload, fn -> nil end)}
  end

  @impl true
  def handle_event("load", _params, socket) do
    if JidokaAdmin.Auth.current?(socket.assigns[:access] || :standalone) do
      {:noreply, assign(socket, :payload, load(socket.assigns.source))}
    else
      {:noreply, push_navigate(socket, to: "/")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <details id={@id} data-payload-kind={elem(@source, 0)} open={if(@payload, do: true)}>
      <summary
        class="w-fit cursor-pointer font-medium"
        phx-click={if(is_nil(@payload), do: "load")}
        phx-target={@myself}
      >
        {caption(@source)}
      </summary>
      <%= case @payload do %>
        <% {:ok, data} -> %>
          <div class="mt-2 grid min-w-0 gap-3">
            <p :if={data.note} class="text-sm">{data.note}</p>
            <div :for={message <- data.messages} class="grid min-w-0 gap-1">
              <p class="text-sm font-medium">{message.label}</p>
              <pre class="jidoka-admin-trace-content">{message.text}</pre>
            </div>
            <%= if data.messages == [] do %>
              <pre class="jidoka-admin-trace-content">{data.json}</pre>
            <% else %>
              <details>
                <summary class="w-fit cursor-pointer">View JSON</summary>
                <pre class="jidoka-admin-trace-content mt-1">{data.json}</pre>
              </details>
            <% end %>
          </div>
        <% {:error, _reason} -> %>
          <UI.Feedback.alert id={@id <> "-missing"} tone="warning">
            This payload is unavailable in the saved records.
          </UI.Feedback.alert>
        <% nil -> %>
          <p class="text-sm">Loading payload…</p>
      <% end %>
    </details>
    """
  end

  defp caption({:chat_message, _turn, _stage}), do: "Chat message"
  defp caption({:ai_message, _agent, _session, _entry}), do: "AI message content"
  defp caption({:model_request, _turn, _event}), do: "Full model context"
  defp caption({:model_summary, _agent, _session, _entry}), do: "Saved context summary"
  defp caption({:action, _agent, _session, _entry}), do: "Action input and result"

  defp load({:chat_message, turn, stage}) do
    with {:ok, message} <- Chat.inspect_turn_message(turn, stage) do
      label = if stage == :submitted, do: "Submitted Chat message", else: "Published Chat reply"
      document(message, text_blocks([%{label: label, text: message.text}]))
    end
  end

  defp load({:model_request, turn, event}) do
    with {:ok, request} <- Chat.turn_model_request(turn, event) do
      messages =
        for message <- get_in(request, ["context", "messages"]) || [] do
          %{label: message_label(message), text: content_text(message["content"])}
        end

      document(
        request,
        text_blocks(messages),
        "Messages in request order. JSON also includes tool calls, tool definitions, and generation settings."
      )
    end
  end

  defp load({kind, agent, session, entry}) do
    with {:ok, payload} <- Runtime.session_trace_payload(agent, session, entry) do
      session_document(kind, payload)
    end
  end

  defp session_document(:ai_message, payload) do
    message = %{label: message_label(payload), text: content_text(payload["content"])}
    document(payload, text_blocks([message]))
  end

  defp session_document(:action, payload) do
    document(Map.take(payload, ["input", "output", "status", "tool_name", "tool_call_id"]), [])
  end

  defp session_document(:model_summary, payload) do
    summary =
      for {stage, encoded} <- payload["context"] || %{},
          stage in ["before", "after"],
          {:ok, snapshot} <- [Snapshot.decode(encoded)],
          into: %{} do
        {stage, safe_summary(snapshot)}
      end

    if summary == %{} do
      {:error, :trace_payload_not_found}
    else
      document(
        summary,
        [],
        "The saved attempt records context counts and tools. Open Full model context on a Model request event to see its messages."
      )
    end
  end

  defp safe_summary(snapshot) do
    request = Map.take(snapshot["request"] || %{}, ["model", "context"])
    response = Map.take(snapshot["response"] || %{}, ["status", "context"])

    snapshot
    |> Map.take(["stage", "digest", "shape", "captured_at_ms"])
    |> Map.merge(%{"request" => request, "response" => response})
  end

  defp document(data, messages, note \\ nil) do
    with {:ok, json} <- Jason.encode(data, pretty: true) do
      {:ok, %{json: json, messages: messages, note: note}}
    end
  end

  defp message_label(%{"role" => role, "name" => name}) when is_binary(name),
    do: "#{Phoenix.Naming.humanize(role)} · #{name}"

  defp message_label(%{"role" => role}) when is_binary(role), do: Phoenix.Naming.humanize(role)
  defp message_label(_message), do: "Message"

  defp content_text(content) when is_binary(content), do: content

  defp content_text(content) when is_list(content) do
    content
    |> Enum.flat_map(fn
      %{"text" => text} when is_binary(text) -> [text]
      _other -> []
    end)
    |> Enum.join("\n")
  end

  defp content_text(_content), do: ""

  defp text_blocks(messages), do: Enum.reject(messages, &(&1.text in [nil, ""]))
end
