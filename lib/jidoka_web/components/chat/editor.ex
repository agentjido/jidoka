defmodule JidokaWeb.Chat.Editor do
  @moduledoc false
  use JidokaWeb, :html

  attr :id, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :mention_enabled, :boolean, default: false
  attr :operator, :string, default: nil
  attr :hint_id, :string, required: true
  attr :text_required, :boolean, required: true
  attr :preview, :boolean, required: true

  def surface(assigns) do
    ~H"""
    <div
      id={@id}
      class="chat-editor-input"
      phx-hook={if(!@preview, do: "ChatEditor")}
      phx-update={if(!@preview, do: "ignore")}
      data-operator={@operator}
      data-mention-enabled={to_string(@mention_enabled)}
      data-hint-id={@hint_id}
    >
      <div data-editor-fallback>
        <.input
          field={@field}
          id={"#{@id}-text"}
          type="textarea"
          aria-label={@label}
          aria-describedby={@operator && @hint_id}
          placeholder={@label}
          class="chat-composer-text"
          rows="2"
          required={@text_required}
          readonly={@preview}
        />
      </div>
      <%= unless @preview do %>
        <div
          id={"#{@id}-surface"}
          class="chat-edit-surface"
          data-editor-surface
          data-placeholder={@label}
          contenteditable="true"
          role="textbox"
          aria-multiline="true"
          aria-label={@label}
          aria-describedby={@operator && @hint_id}
          hidden
        ></div>
        <div
          data-editor-tools
          class="chat-edit-tools"
          role="group"
          aria-label="Message formatting"
          hidden
        >
          <button type="button" data-editor-command="bold" aria-label="Bold" title="Bold">
            <strong>B</strong>
          </button>
          <button type="button" data-editor-command="italic" aria-label="Italic" title="Italic">
            <em>I</em>
          </button>
        </div>
      <% end %>
    </div>
    """
  end
end
