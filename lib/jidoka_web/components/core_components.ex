defmodule JidokaWeb.CoreComponents do
  @moduledoc """
  Provides the core components that Jidoka templates import.

  Each component keeps the Phoenix call form, such as `<.button>` and
  `<.input field={...}>`, and renders the matching
  [Jidoka UI](https://github.com/agentjido/jidoka_ui) component. The Jidoka UI
  styles apply inside the `.jidoka-ui` scope that the root layout sets on
  `<body>`.

  Icons use [Heroicons](https://heroicons.com). See `icon/1`.
  """
  use Phoenix.Component
  use Gettext, backend: JidokaWeb.Gettext

  alias Jidoka.UI
  alias Phoenix.LiveView.JS

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash
        id="welcome-back"
        kind={:info}
        phx-mounted={show("#welcome-back") |> JS.remove_attribute("hidden")}
        hidden
      >
        Welcome Back!
      </.flash>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <UI.Feedback.alert
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      title={@title}
      tone={if(@kind == :error, do: "danger", else: "info")}
      urgency={if(@kind == :error, do: "assertive", else: "polite")}
      dismissible
      on_dismiss={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
      close_label={gettext("close")}
      class="jidoka-flash"
      {@rest}
    >
      {msg}
    </UI.Feedback.alert>
    """
  end

  @doc """
  Renders a button, or a link styled as a button when it has `href`,
  `navigate`, or `patch`.

  A button submits its form unless it sets `type`. The default variant is
  `secondary`.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" variant="primary">Send!</.button>
      <.button navigate={~p"/"}>Home</.button>
  """
  attr :rest, :global,
    include: ~w(href navigate patch method download name value disabled form type)

  attr :class, :any, default: nil
  attr :variant, :string, values: [nil | ~w(primary secondary quiet danger)], default: nil
  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    if rest[:href] || rest[:navigate] || rest[:patch] do
      assigns =
        assign(assigns,
          link_variant: link_variant(assigns.variant),
          link_rest: Map.drop(rest, [:href, :navigate, :patch, :type, :disabled, :form, :value])
        )

      ~H"""
      <UI.Navigation.link
        href={@rest[:href]}
        navigate={@rest[:navigate]}
        patch={@rest[:patch]}
        variant={@link_variant}
        class={@class}
        {@link_rest}
      >
        {render_slot(@inner_block)}
      </UI.Navigation.link>
      """
    else
      assigns =
        assign(assigns,
          button_variant: assigns.variant || "secondary",
          button_type: rest[:type] || "submit",
          button_disabled: !!rest[:disabled],
          button_rest: Map.drop(rest, [:type, :disabled])
        )

      ~H"""
      <UI.Button.button
        variant={@button_variant}
        type={@button_type}
        disabled={@button_disabled}
        class={@class}
        {@button_rest}
      >
        {render_slot(@inner_block)}
      </UI.Button.button>
      """
    end
  end

  defp link_variant(variant) when variant in ["primary", "quiet"], do: variant
  defp link_variant(_variant), do: "secondary"

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  `class` adds classes to the native control. `error_class` adds classes to
  the control when the field has errors.

  ## Examples

  ```heex
  <.input field={@form[:email]} type="email" />
  <.input name="my-input" errors={["oh no!"]} />
  <.input field={@form[:user_type]} type="select" options={["Admin": "admin", "User": "user"]} />
  ```
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               search select tel text textarea time url week hidden)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"
  attr :class, :any, default: nil, doc: "extra classes on the native control"
  attr :error_class, :any, default: nil, doc: "extra control classes when the field has errors"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(assigns) do
    assigns =
      assigns
      |> assign_new(:name, fn -> nil end)
      |> assign_new(:value, fn -> nil end)
      |> assign(
        ui_checked: assigns[:checked],
        ui_options: assigns[:options] || [],
        ui_disabled: !!assigns.rest[:disabled],
        ui_required: !!assigns.rest[:required],
        ui_rest:
          assigns.rest
          |> Map.drop([:disabled, :required])
          |> Map.put(:multiple, assigns.multiple)
      )

    ~H"""
    <UI.Field.input
      id={@id}
      name={@name}
      label={@label}
      type={@type}
      value={@value}
      errors={@errors}
      options={@ui_options}
      prompt={@prompt}
      checked={@ui_checked}
      disabled={@ui_disabled}
      required={@ui_required}
      control_class={[@class, @errors != [] && @error_class]}
      {@ui_rest}
    />
    """
  end

  @doc """
  Renders a page header with a title, an optional description, and actions.
  """
  attr :title, :string, required: true
  attr :description, :string, default: nil
  attr :rest, :global
  slot :actions

  def header(assigns) do
    ~H"""
    <UI.Layout.page_header title={@title} description={@description} {@rest}>
      <:actions :if={@actions != []}>{render_slot(@actions)}</:actions>
    </UI.Layout.page_header>
    """
  end

  @doc """
  Renders a table.

  ## Examples

      <.table id="users" label="Users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
      </.table>
  """
  attr :id, :string, required: true
  attr :label, :string, default: nil, doc: "the accessible name; defaults to the id"
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"
  attr :row_click, :any, default: nil, doc: "the function for handling phx-click on each row"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <UI.Table.table label={@label || @id}>
      <thead>
        <tr>
          <th :for={col <- @col} scope="col">{col[:label]}</th>
          <th :if={@action != []} scope="col">
            <span class="sr-only">{gettext("Actions")}</span>
          </th>
        </tr>
      </thead>
      <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
        <tr :for={row <- @rows} id={@row_id && @row_id.(row)}>
          <td
            :for={col <- @col}
            phx-click={@row_click && @row_click.(row)}
            class={@row_click && "hover:cursor-pointer"}
          >
            {render_slot(col, @row_item.(row))}
          </td>
          <td :if={@action != []}>
            <div class="jidoka-actions">
              <%= for action <- @action do %>
                {render_slot(action, @row_item.(row))}
              <% end %>
            </div>
          </td>
        </tr>
      </tbody>
    </UI.Table.table>
    """
  end

  @doc """
  Renders a list of labelled facts.

  ## Examples

      <.list>
        <:item title="Title">{@post.title}</:item>
        <:item title="Views">{@post.views}</:item>
      </.list>
  """
  attr :rest, :global

  slot :item, required: true do
    attr :title, :string, required: true
  end

  def list(assigns) do
    ~H"""
    <UI.Data.facts {@rest}>
      <:item :for={item <- @item} label={item.title}>{render_slot(item)}</:item>
    </UI.Data.facts>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  Icons are extracted from the `deps/heroicons` directory and bundled within
  your compiled app.css by the plugin in `assets/vendor/heroicons.js`.

  ## Examples

      <.icon name="hero-x-mark" />
      <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
  """
  attr :name, :string, required: true
  attr :class, :any, default: "size-4"

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition:
        {"transition-all ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all ease-in duration-200", "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    # The error messages in forms and APIs are generated dynamically, so
    # translate them with the Gettext backend as the first argument.
    # Translations are in the errors.po file (the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(JidokaWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(JidokaWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
