defmodule JidokaWeb.Chat.LuaCalls do
  @moduledoc false
  use JidokaWeb, :html

  alias Phoenix.LiveView.JS

  attr :inspection, :map, required: true

  def panel(assigns) do
    ~H"""
    <section id="chat-lua-calls" class="chat-lua-calls" aria-labelledby="chat-lua-calls-title">
      <div class="chat-lua-header">
        <h2 id="chat-lua-calls-title" class="flex items-center gap-2">
          <.icon name="hero-code-bracket" class="size-4" /> Lua calls
        </h2>
        <button
          id="chat-lua-close"
          type="button"
          class="chat-thread-link"
          phx-click="close-lua-calls"
          aria-label="Close Lua calls"
        >
          <.icon name="hero-x-mark" class="size-4" />
        </button>
      </div>
      <p :if={@inspection[:unavailable?]} class="chat-lua-empty">Could not load Lua calls.</p>
      <p :if={!@inspection[:unavailable?] && @inspection.calls == []} class="chat-lua-empty">
        No Lua calls saved for this message.
      </p>
      <div :if={@inspection.calls != []} class="chat-lua-list">
        <details
          :for={{call, index} <- Enum.with_index(@inspection.calls, 1)}
          id={"chat-lua-#{@inspection.message_id}-#{index}"}
          phx-mounted={JS.ignore_attributes("open")}
          class="chat-lua-call"
        >
          <summary>
            <code>run_lua</code>
            <span role="status" class="chat-lua-status">{status_label(call.status)}</span>
            <span :if={call[:duration_ms]} class="chat-lua-duration">{call.duration_ms} ms</span>
          </summary>
          <div class="chat-lua-detail">
            <div :if={call[:script]}>
              <h3>Script</h3>
              <pre><code class="chat-lua-script">{call.script}</code></pre>
            </div>
            <div :if={call[:output]}>
              <h3>Result</h3>
              <pre><code class="chat-lua-output">{call.output}</code></pre>
            </div>
            <div :if={call[:error]}>
              <h3>Error</h3>
              <pre><code class="chat-lua-error">{call.error}</code></pre>
            </div>
          </div>
        </details>
      </div>
    </section>
    """
  end

  defp status_label(:running), do: "Running"
  defp status_label(:ok), do: "Completed"
  defp status_label(:error), do: "Failed"
  defp status_label(:interrupted), do: "Interrupted"
end
