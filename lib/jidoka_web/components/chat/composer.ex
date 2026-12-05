defmodule JidokaWeb.Chat.Composer do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI

  @doc "Returns the DOM ID of the composer for a draft."
  def composer_id(form_id, retry), do: "#{form_id}-composer-#{retry}"

  attr :id, :string, required: true
  attr :form, :any, required: true
  attr :label, :string, required: true
  attr :submit, :string, default: nil
  attr :change, :string, default: nil
  attr :mention_options, :list, default: []
  attr :operator_skills, :list, default: []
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
    retry = assigns.form[:retry].value

    assigns =
      assigns
      |> assign(:composer_id, composer_id(assigns.id, retry))
      |> assign(:suggestions, suggestions(assigns))
      |> assign(:dictation_options, dictation_options(assigns, retry))

    ~H"""
    <.form for={@form} id={@id} phx-change={@change} phx-submit={@submit} class="chat-post-form">
      <input type="hidden" name={@form[:retry].name} value={@form[:retry].value} />
      <span :if={@operator} id={@hint_id} class="jidoka-visually-hidden">
        Type @op to mention {@operator}. Type @ and an Agent ID to mention another Agent.
      </span>
      <UI.Chat.composer
        id={@composer_id}
        field={@form[:text]}
        label={@label}
        rich={!@preview}
        disabled={@preview}
        suggestions={@suggestions}
        dictation={@dictation_options}
        describedby={@operator && @hint_id}
      >
        <:context :if={@context != []}>{render_slot(@context)}</:context>
        <:tools :if={@add != []}>{render_slot(@add)}</:tools>
        <:actions>
          <select
            :if={@mention_options != []}
            id={"chat-mention-#{@form[:retry].value}"}
            name={@form[:mention].name}
            class="jidoka-input chat-mention-select"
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
          <UI.Navigation.link
            :if={@dictation_settings && !@dictation && !@preview}
            navigate={@dictation_settings}
            variant="quiet"
            class="jidoka-chat-trigger"
            aria-label="Set up dictation"
            title="Set up dictation"
            data-dictation-setup
          >
            <.icon name="hero-microphone" class="size-5" />
          </UI.Navigation.link>
          <UI.Button.button
            :if={!@responding}
            id={"#{@composer_id}-send"}
            type="submit"
            variant="primary"
            disabled={@preview}
            aria-label="Send message"
            title="Send message"
            aria-keyshortcuts={if(!@preview, do: "Meta+Enter Control+Enter")}
            data-chat-send
          >
            <.icon name="hero-paper-airplane" class="size-5" />
          </UI.Button.button>
          <UI.Button.button
            :if={@responding}
            disabled
            variant="secondary"
            aria-label="Stop response"
          >
            <.icon name="hero-stop" class="size-5" />
          </UI.Button.button>
        </:actions>
      </UI.Chat.composer>
      <p :if={@keyboard_hint} class="chat-keyboard-hint">
        <UI.Content.kbd>⌘</UI.Content.kbd>
        or
        <UI.Content.kbd>Ctrl</UI.Content.kbd>
        +
        <UI.Content.kbd>Enter</UI.Content.kbd>
        to send
      </p>
    </.form>
    """
  end

  defp suggestions(%{preview: true}), do: []

  defp suggestions(assigns) do
    [
      %{
        trigger: "/",
        title: "Chat commands",
        items: [
          %{
            label: "/attach",
            description: "Attach files or images",
            aliases: ["attach"],
            control: "#chat-attach-files input"
          },
          %{
            label: "/dictate",
            description: "Start dictation",
            aliases: ["dictate"],
            control: "[data-dictation-mic]"
          }
        ]
      },
      skill_group(assigns.operator_skills),
      mention_group(assigns.mention_options, assigns.form[:mention].name)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp skill_group([]), do: nil

  defp skill_group(skills) do
    %{
      trigger: "$",
      title: "Operator skills",
      items:
        Enum.map(skills, fn skill ->
          %{
            label: "$" <> skill.name,
            description: skill.description,
            aliases: [skill.name],
            insert: "$" <> skill.name <> " "
          }
        end)
    }
  end

  defp mention_group([], _field), do: nil

  defp mention_group(options, field) do
    %{
      trigger: "@",
      title: "Room Agents",
      field: field,
      items:
        Enum.map(options, fn {name, id} ->
          %{label: name, value: id, aliases: [id | if(id == "operator", do: ["op"], else: [])]}
        end)
    }
  end

  defp dictation_options(%{dictation: nil}, _retry), do: nil
  defp dictation_options(%{preview: true}, _retry), do: nil

  defp dictation_options(%{dictation: dictation, dictation_limits: limits}, retry) do
    %{
      provider: dictation.provider,
      model: dictation.model,
      duration_ms: limits.duration_ms,
      max_bytes: limits.bytes,
      upload: "dictation",
      draft: retry
    }
  end

  attr :id, :string, required: true
  attr :agents, :list, required: true

  def add_menu(assigns) do
    ~H"""
    <UI.Chat.action_menu id={@id} label="Add to message" side="top" align="start">
      <:icon><.icon name="hero-plus" class="size-5" /></:icon>
      <:item label="Attach file" click="noop" disabled />
      <:item label="Attach image" click="noop" disabled />
      <:submenu
        label="Mention an Agent"
        items={Enum.map(@agents, &%{label: &1, click: "noop", disabled: true})}
      />
    </UI.Chat.action_menu>
    """
  end

  attr :id, :string, required: true
  attr :text, :string, required: true

  def queued(assigns) do
    ~H"""
    <UI.Chat.queue id={@id} message={@text}>
      <:actions>
        <UI.Button.button variant="quiet" disabled>Edit</UI.Button.button>
        <UI.Button.button variant="quiet" disabled>Send now</UI.Button.button>
        <UI.Button.button variant="quiet" disabled aria-label="Remove queued message">
          <.icon name="hero-x-mark" class="size-4" />
        </UI.Button.button>
      </:actions>
    </UI.Chat.queue>
    """
  end

  attr :label, :string, required: true

  def chip(assigns) do
    ~H"""
    <UI.Chat.draft_items label="Preview attachments">
      <:item label={@label} disabled />
    </UI.Chat.draft_items>
    """
  end
end
