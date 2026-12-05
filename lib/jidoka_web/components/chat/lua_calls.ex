defmodule JidokaWeb.Chat.LuaCalls do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI
  alias Phoenix.LiveView.JS

  attr :inspection, :map, required: true

  def panel(assigns) do
    ~H"""
    <section id="chat-lua-calls" class="chat-lua-calls" aria-label="Lua calls">
      <UI.Chat.room_header title="Lua calls">
        <:actions>
          <UI.Button.button
            id="chat-lua-close"
            variant="quiet"
            class="jidoka-chat-trigger"
            phx-click="close-lua-calls"
            aria-label="Close Lua calls"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </UI.Button.button>
        </:actions>
      </UI.Chat.room_header>
      <p :if={@inspection[:unavailable?]} id="chat-lua-unavailable" role="status">
        Could not load Lua calls.
      </p>
      <p
        :if={!@inspection[:unavailable?] && @inspection.calls == []}
        id="chat-lua-empty"
        role="status"
      >
        No Lua calls saved for this message.
      </p>
      <div :if={@inspection.calls != []} class="chat-lua-list">
        <UI.Navigation.disclosure
          :for={{call, index} <- Enum.with_index(@inspection.calls, 1)}
          id={"chat-lua-#{@inspection.message_id}-#{index}"}
          phx-mounted={JS.ignore_attributes("open")}
          variant="section"
        >
          <:summary>
            <code>run_lua</code>
            <span role="status" data-lua-status>
              <UI.Feedback.status_indicator
                state={status_state(call.status)}
                label={status_label(call.status)}
              />
            </span>
            <small :if={call[:duration_ms]} data-lua-duration>{call.duration_ms} ms</small>
          </:summary>
          <div class="chat-lua-detail">
            <.section :if={call[:script]} title="Script" text={call.script} part="script" />
            <.section :if={call[:output]} title="Result" text={call.output} part="output" />
            <.section :if={call[:error]} title="Error" text={call.error} part="error" />
          </div>
        </UI.Navigation.disclosure>
      </div>
    </section>
    """
  end

  attr :title, :string, required: true
  attr :text, :string, required: true
  attr :part, :string, required: true

  defp section(assigns) do
    ~H"""
    <div>
      <h3>{@title}</h3>
      <UI.Content.code_block text={@text} data-lua={@part} />
    </div>
    """
  end

  defp status_state(:running), do: "running"
  defp status_state(:ok), do: "complete"
  defp status_state(:error), do: "failed"
  defp status_state(:interrupted), do: "incomplete"

  defp status_label(:running), do: "Running"
  defp status_label(:ok), do: "Completed"
  defp status_label(:error), do: "Failed"
  defp status_label(:interrupted), do: "Interrupted"
end
