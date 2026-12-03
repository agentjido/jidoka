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
  attr :keyboard_hint, :boolean, default: false
  attr :hint_id, :string, default: "chat-operator-mention-hint"
  attr :responding, :boolean, default: false
  attr :preview, :boolean, default: false
  slot :context
  slot :add

  def editor(assigns) do
    ~H"""
    <.form for={@form} id={@id} phx-change={@change} phx-submit={@submit} class="chat-composer">
      {render_slot(@context)}
      <input type="hidden" name={@form[:retry].name} value={@form[:retry].value} />
      <div class="chat-composer-editor">
        {render_slot(@add)}
        <Editor.surface
          id={"chat-editor-#{@form[:retry].value}"}
          field={@form[:text]}
          label={@label}
          operator={@operator}
          hint_id={@hint_id}
          text_required={@text_required}
          preview={@preview}
        />
        <button
          :if={!@responding}
          type="submit"
          disabled={@preview}
          class="chat-send"
          aria-label="Send message"
          title="Send message"
          aria-keyshortcuts={if(!@preview, do: "Meta+Enter Control+Enter")}
        >
          <.icon name="hero-paper-airplane" class="size-5" />
          <span class="sr-only">Send</span>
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
      <p :if={@keyboard_hint} class="chat-keyboard-hint">
        <kbd>⌘</kbd> or <kbd>Ctrl</kbd> + <kbd>Enter</kbd> to send
      </p>
      <div :if={@operator || @mention_options != []} class="chat-composer-tools">
        <p :if={@operator} id={@hint_id}>
          Type <kbd>@op</kbd> to mention {@operator}.
        </p>
        <.input
          :if={@mention_options != []}
          field={@form[:mention]}
          id={"chat-mention-#{@form[:retry].value}"}
          type="select"
          label="Mention an Agent"
          options={@mention_options}
          prompt="No mention"
          disabled={@preview}
        />
      </div>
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
