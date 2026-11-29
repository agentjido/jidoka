defmodule JidokaWeb.Chat.Composer do
  @moduledoc false
  use JidokaWeb, :html

  alias JidokaWeb.Chat.Editor

  attr :id, :string, required: true
  attr :form, :any, required: true
  attr :label, :string, required: true
  attr :submit, :string, default: nil
  attr :change, :string, default: nil
  attr :text_required, :boolean, default: true
  attr :mention_options, :list, default: []
  attr :operator, :string, default: nil
  attr :hint_id, :string, default: "chat-operator-mention-hint"
  attr :keyboard_hint, :boolean, default: false
  attr :dictation, :map, default: nil
  attr :dictation_settings, :string, default: nil
  attr :dictation_limits, :map, default: %{}
  attr :responding, :boolean, default: false
  attr :preview, :boolean, default: false
  slot :context
  slot :add

  def editor(assigns) do
    assigns = assign(assigns, :draft_key, "#{assigns.id}-#{assigns.form[:retry].value}")

    ~H"""
    <.form for={@form} id={@id} phx-change={@change} phx-submit={@submit} class="chat-composer">
      {render_slot(@context)}
      <input type="hidden" name={@form[:retry].name} value={@form[:retry].value} />
      <Editor.surface
        id={"chat-editor-#{@form[:retry].value}"}
        field={@form[:text]}
        label={@label}
        operator={@operator}
        mention_enabled={@mention_options != []}
        hint_id={@hint_id}
        text_required={@text_required}
        preview={@preview}
      />
      <div :if={@operator || @mention_options != []} class="chat-composer-options">
        <span :if={@operator} id={@hint_id} class="sr-only">
          Type @op to mention {@operator}.
        </span>
        <select
          id={"chat-mention-#{@form[:retry].value}"}
          name={@form[:mention].name}
          aria-label="Mention an Agent"
          data-mention-select
          disabled={@preview}
        >
          <option value="">No mention</option>
          <option
            :for={{name, id} <- @mention_options}
            value={id}
            selected={@form[:mention].value == id}
          >
            {name}
          </option>
        </select>
      </div>
      <div class="chat-composer-actions">
        <div class="chat-composer-tools" data-dictation-idle>
          {render_slot(@add)}
          <div
            :if={@mention_options != []}
            id={"#{@draft_key}-mention-actions"}
            class="chat-mention-actions"
            phx-update="ignore"
          >
            <button
              id={"#{@id}-mention"}
              type="button"
              class="chat-composer-tool"
              data-mention-open
              aria-label="Mention an Agent"
              aria-expanded="false"
              title="Mention an Agent"
              hidden
            >
              <span aria-hidden="true">@</span>
            </button>
            <button type="button" class="chat-mention-chip" data-mention-chip hidden>
              <span data-mention-name></span>
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>
        </div>
        <div
          id={"#{@draft_key}-dictation-controls"}
          class="chat-dictation-controls"
          phx-update="ignore"
          data-dictation-controls
          hidden
        >
          <button
            type="button"
            class="chat-composer-tool"
            data-dictation-cancel
            aria-label="Cancel recording"
            title="Cancel"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
          <canvas
            class="chat-dictation-meter"
            data-dictation-meter
            width="480"
            height="28"
            aria-hidden="true"
            hidden
          ></canvas>
          <span class="chat-dictation-time" data-dictation-time aria-hidden="true" hidden>0:00</span>
          <span class="chat-dictation-status" data-dictation-status role="status"></span>
          <button
            type="button"
            class="chat-composer-tool chat-dictation-stop"
            data-dictation-stop
            aria-label="Stop recording"
            title="Stop recording"
            hidden
          >
            <.icon name="hero-stop-solid" class="size-4" />
          </button>
        </div>
        <.link
          :if={@dictation_settings && !@dictation && !@preview}
          navigate={@dictation_settings}
          class="chat-composer-tool chat-dictation-mic"
          aria-label="Set up dictation"
          title="Set up dictation"
          data-dictation-setup
        >
          <.icon name="hero-microphone" class="size-5" />
        </.link>
        <button
          :if={@dictation && !@preview}
          id={"#{@id}-microphone"}
          phx-update="ignore"
          type="button"
          class="chat-composer-tool chat-dictation-mic"
          data-dictation-mic
          data-model={@dictation.model}
          data-provider={@dictation.provider}
          data-duration-ms={@dictation_limits.duration_ms}
          data-max-bytes={@dictation_limits.bytes}
          aria-label="Start dictation"
          title="Start dictation"
        >
          <.icon name="hero-microphone" class="size-5" />
        </button>
        <button
          :if={!@responding}
          id={"#{@draft_key}-send"}
          phx-update="ignore"
          type="submit"
          disabled={@preview}
          class="chat-send"
          aria-label="Send message"
          title="Send message"
          aria-keyshortcuts={if(!@preview, do: "Meta+Enter Control+Enter")}
          data-composer-send
        >
          <.icon name="hero-paper-airplane" class="size-5" />
        </button>
        <button
          :if={@responding}
          type="button"
          disabled
          class="chat-send chat-stop"
          aria-label="Stop response"
        >
          <.icon name="hero-stop" class="size-5" />
        </button>
      </div>
      <div
        :if={@mention_options != [] && !@preview}
        id={"#{@draft_key}-mention-picker"}
        class="chat-mention-picker"
        phx-update="ignore"
        data-mention-picker
        hidden
      >
        <label class="sr-only" for={"#{@id}-mention-search"}>Find a room Agent</label>
        <input
          id={"#{@id}-mention-search"}
          type="search"
          placeholder="Find an Agent"
          autocomplete="off"
          data-mention-search
        />
        <div data-mention-results role="group" aria-label="Room Agents"></div>
        <p data-mention-empty hidden>No matching Agents</p>
      </div>
      <div
        id={"#{@draft_key}-dictation-notice"}
        class="chat-dictation-notice"
        phx-update="ignore"
        data-dictation-notice
        hidden
      >
        <p data-dictation-message role="status"></p>
        <button type="button" data-dictation-confirm hidden>Record</button>
        <button type="button" data-dictation-retry hidden>Retry</button>
        <button type="button" data-dictation-discard>Dismiss</button>
      </div>
      <p :if={@keyboard_hint} class="chat-keyboard-hint">
        <kbd>⌘</kbd> or <kbd>Ctrl</kbd> + <kbd>Enter</kbd> to send
      </p>
    </.form>
    """
  end

  attr :id, :string, required: true
  attr :agents, :list, required: true

  def add_menu(assigns) do
    ~H"""
    <details id={@id} class="chat-add-menu">
      <summary aria-label="Add to message" title="Add to message">
        <.icon name="hero-plus" class="size-5" />
      </summary>
      <div class="chat-add-options">
        <button type="button" disabled><.icon name="hero-paper-clip" class="size-4" /> Attach file</button>
        <button type="button" disabled><.icon name="hero-photo" class="size-4" /> Attach image</button>
        <details id={"#{@id}-agents"}>
          <summary><.icon name="hero-sparkles" class="size-4" /> Mention an Agent</summary>
          <ul>
            <li :for={name <- @agents}><button type="button" disabled>{name}</button></li>
          </ul>
        </details>
      </div>
    </details>
    """
  end

  attr :id, :string, required: true
  attr :text, :string, required: true

  def queued(assigns) do
    ~H"""
    <div id={@id} class="chat-queue">
      <.icon name="hero-clock" class="size-4" />
      <div><small>Queued after the current response</small><strong>{@text}</strong></div>
      <div class="chat-preview-actions">
        <button type="button" disabled>Edit</button>
        <button type="button" disabled>Send now</button>
        <button type="button" disabled aria-label="Remove queued message">
          <.icon name="hero-x-mark" class="size-4" />
        </button>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :icon, :string, default: "hero-paper-clip"

  def chip(assigns) do
    ~H"""
    <span class="chat-attachment-chip">
      <.icon name={@icon} class="size-4" /> {@label}
      <button type="button" disabled aria-label={"Remove #{@label}"}><.icon
        name="hero-x-mark"
        class="size-4"
      /></button>
    </span>
    """
  end
end
