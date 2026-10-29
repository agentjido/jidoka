defmodule JidokaWeb.ActorWorkbenchLive.Components do
  @moduledoc false

  use JidokaWeb, :html

  @themes [light: "github_light", dark: "github_dark"]
  @syntax_highlight [
    engine: :lumis,
    opts: [
      formatter: {:html_multi_themes, themes: @themes, default_theme: "light-dark()"}
    ]
  ]

  attr :status, :atom, required: true

  def status_badge(assigns) do
    ~H"""
    <span class={["badge badge-sm capitalize", status_badge_class(@status)]}>
      {@status}
    </span>
    """
  end

  attr :source, :string, required: true, values: ~w(stored derived runtime ui)

  def source_badge(assigns) do
    ~H"""
    <span class={["badge badge-sm uppercase", source_badge_class(@source)]}>
      {@source}
    </span>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :source, :string, required: true, values: ~w(stored derived runtime)
  attr :json, :string, required: true

  def json_panel(assigns) do
    assigns = assign(assigns, :highlighted_json, highlight_json(assigns.json))

    ~H"""
    <section id={@id} class="space-y-3">
      <header class="flex items-start justify-between gap-4">
        <div>
          <h3 class="font-semibold">{@title}</h3>
          <p class="text-sm text-base-content/60">{@description}</p>
        </div>
        <.source_badge source={@source} />
      </header>
      <div class="overflow-hidden rounded-box bg-base-200 text-base-content">
        <div class="flex gap-2 px-5 pb-4 pt-5" aria-hidden="true">
          <span class="size-3 rounded-full bg-base-content/30"></span>
          <span class="size-3 rounded-full bg-base-content/30"></span>
          <span class="size-3 rounded-full bg-base-content/30"></span>
        </div>
        <pre class="overflow-x-auto px-5 pb-5 text-sm"><code translate="no" tabindex="0">{@highlighted_json}</code></pre>
      </div>
    </section>
    """
  end

  attr :content, :string, required: true
  attr :bare, :boolean, default: false

  def markdown(assigns) do
    assigns = assign(assigns, :html, render_markdown(assigns.content))

    ~H"""
    <div :if={@bare} class="jidoka-markdown">
      {@html}
    </div>
    <div :if={!@bare} class="chat chat-start w-full">
      <div class="chat-header mb-1 text-xs opacity-60">Actor response</div>
      <div class="chat-bubble chat-bubble-success max-w-full overflow-x-auto">
        {@html}
      </div>
    </div>
    """
  end

  attr :id, :string, default: nil
  attr :icon, :string, default: "hero-information-circle"
  slot :inner_block, required: true

  def empty_state(assigns) do
    ~H"""
    <div
      id={@id}
      class="alert alert-vertical border border-dashed border-base-300 bg-base-200/50 py-8 text-center"
    >
      <.icon name={@icon} class="size-6 opacity-40" />
      <div class="text-sm text-base-content/60">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  attr :class, :string, default: nil
  attr :label, :string, default: "Jidoka"

  def agent_mark(assigns) do
    ~H"""
    <span class={["jidoka-agent-mark", @class]} aria-label={@label}>
      <svg viewBox="0 0 32 32" role="img" aria-hidden="true">
        <path d="M10.2 19.5c-2.8-3.1-1.1-6.1 1.6-8.5 1.9-1.8 3.5-3.8 3.2-6.8 4.2 3.2 5 7.1 2.5 10.4-1.4 1.9-3.8 2.9-4.8 5.4-.6 1.6-.3 3.1.6 4.4-2.1-1.2-3.1-2.8-3.1-4.9Z" />
        <path d="M17 23.8c-1.2-2.4-.1-4.4 1.7-6.1 1.7-1.6 2.6-3.2 2.5-5.2 3.4 3.2 3.9 6.4 1.9 9-1.4 1.8-3.6 2.7-4.5 5.1-.8-.8-1.3-1.7-1.6-2.8Z" />
      </svg>
    </span>
    """
  end

  attr :tab, :string, required: true
  attr :view, :string, required: true
  attr :maximized, :boolean, required: true
  attr :customers, :list, required: true

  def workspace_canvas(assigns) do
    customer_form =
      to_form(
        %{
          "name" => "Acme Corp",
          "company" => "Acme Corporation",
          "status" => "Active",
          "owner" => "Jane Doe",
          "notes" => "Review the renewal plan before the next customer meeting."
        },
        as: :workspace_customer
      )

    assigns = assign(assigns, :customer_form, customer_form)

    ~H"""
    <section id="actor-workspace-canvas" class="jidoka-canvas" aria-label="Agent app workspace">
      <header class="jidoka-canvas-bar">
        <div class="jidoka-canvas-title">
          <strong>Customer Operations</strong>
          <span class="jidoka-live-state"><i></i> Prototype</span>
        </div>
        <nav aria-label="Workspace views" class="jidoka-canvas-mode-nav">
          <button
            :for={
              {tab, label} <- [{"preview", "Preview"}, {"data", "Data"}, {"versions", "Versions"}]
            }
            id={"workspace-tab-#{tab}"}
            type="button"
            phx-click="set-workspace-tab"
            phx-value-tab={tab}
            aria-current={if(@tab == tab, do: "page")}
            class={@tab == tab && "active"}
          >
            {label}
          </button>
        </nav>
        <div class="jidoka-canvas-controls">
          <button
            id="toggle-workspace-maximized"
            type="button"
            phx-click="toggle-workspace-maximized"
            aria-label={if(@maximized, do: "Restore workspace", else: "Maximize workspace")}
          >
            <.icon
              name={if(@maximized, do: "hero-arrows-pointing-in", else: "hero-arrows-pointing-out")}
              class="size-4"
            />
          </button>
          <button
            id="close-workspace"
            type="button"
            phx-click="toggle-workspace"
            aria-label="Close workspace"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </div>
      </header>

      <div :if={@tab == "preview"} class="jidoka-canvas-body">
        <nav class="jidoka-app-tabs" aria-label="Customer Operations sections">
          <button type="button" class="active">Customers</button>
          <button type="button">Projects</button>
          <button type="button">Tasks</button>
        </nav>

        <%= if @view == "table" do %>
          <div class="jidoka-app-heading">
            <div>
              <h2>Customers</h2>
              <p>Manage your customers, view projects and tasks.</p>
            </div>
            <button
              id="new-workspace-customer"
              type="button"
              phx-click="edit-workspace-customer"
              class="jidoka-canvas-primary"
            >
              <.icon name="hero-plus" class="size-4" /> New customer
            </button>
          </div>

          <div class="jidoka-table-tools">
            <label>
              <.icon name="hero-magnifying-glass" class="size-4" />
              <input type="search" placeholder="Search customers…" aria-label="Search customers" />
            </label>
            <select aria-label="Filter customer status">
              <option>All status</option>
              <option>Active</option>
              <option>Prospect</option>
              <option>At risk</option>
            </select>
          </div>

          <div class="jidoka-customer-table-wrap">
            <table id="workspace-customer-table" class="jidoka-customer-table">
              <thead>
                <tr>
                  <th>Customer</th>
                  <th>Company</th>
                  <th>Status</th>
                  <th>Owner</th>
                  <th>Updated <.icon name="hero-arrow-down" class="size-3" /></th>
                  <th><span class="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody>
                <tr :for={customer <- @customers}>
                  <td>
                    <button type="button" phx-click="edit-workspace-customer">{customer.name}</button>
                  </td>
                  <td>{customer.company}</td>
                  <td>
                    <span class={["jidoka-customer-status", customer.tone]}>{customer.status}</span>
                  </td>
                  <td>
                    <span class="jidoka-owner-avatar">{customer.initials}</span>{customer.owner}
                  </td>
                  <td>{customer.updated}</td>
                  <td>
                    <button
                      type="button"
                      phx-click="edit-workspace-customer"
                      aria-label={"Edit #{customer.name}"}
                    ><.icon name="hero-ellipsis-horizontal" class="size-4" /></button>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>

          <footer class="jidoka-table-footer">
            <span>1–6 of 6</span>
            <button type="button" disabled aria-label="Previous page"><.icon
              name="hero-chevron-left"
              class="size-4"
            /></button>
            <button type="button" disabled aria-label="Next page"><.icon
              name="hero-chevron-right"
              class="size-4"
            /></button>
          </footer>
        <% else %>
          <.form
            for={@customer_form}
            id="workspace-customer-form"
            phx-submit="save-workspace-customer"
            class="jidoka-workspace-form"
          >
            <header>
              <div>
                <p>Customer record</p>
                <h2>Edit Acme Corp</h2>
              </div>
              <button type="button" phx-click="close-workspace-editor" aria-label="Close editor"><.icon
                name="hero-x-mark"
                class="size-5"
              /></button>
            </header>
            <div class="jidoka-form-grid">
              <label><span>Customer name</span><input
                name="workspace_customer[name]"
                value="Acme Corp"
              /></label>
              <label><span>Company</span><input
                name="workspace_customer[company]"
                value="Acme Corporation"
              /></label>
              <label><span>Status</span><select name="workspace_customer[status]"><option>
                Active
              </option><option>Prospect</option><option>At risk</option></select></label>
              <label><span>Owner</span><input name="workspace_customer[owner]" value="Jane Doe" /></label>
              <label class="wide"><span>Notes</span><textarea
                name="workspace_customer[notes]"
                rows="5"
              >Review the renewal plan before the next customer meeting.</textarea></label>
            </div>
            <footer>
              <button type="button" phx-click="close-workspace-editor">Cancel</button>
              <button type="submit" class="jidoka-canvas-primary">Save customer</button>
            </footer>
          </.form>
        <% end %>
      </div>

      <div :if={@tab == "data"} id="workspace-data" class="jidoka-canvas-body jidoka-data-view">
        <p class="jidoka-canvas-eyebrow">Workspace data</p>
        <h2>Customer records</h2>
        <p>Six example records back the current workspace preview.</p>
        <dl>
          <div>
            <dt>Source</dt><dd>Local example</dd>
          </div>
          <div>
            <dt>Schema</dt><dd>customers/v1</dd>
          </div>
          <div>
            <dt>Records</dt><dd>6</dd>
          </div>
        </dl>
      </div>

      <div
        :if={@tab == "versions"}
        id="workspace-versions"
        class="jidoka-canvas-body jidoka-version-view"
      >
        <p class="jidoka-canvas-eyebrow">Generated app history</p>
        <h2>Versions</h2>
        <article><strong>Version 2</strong><span>Current preview</span><time>Now</time></article>
        <article>
          <strong>Version 1</strong><span>Initial customer table</span><time>Earlier</time>
        </article>
      </div>
    </section>
    """
  end

  defp status_badge_class(:running), do: "badge-success"
  defp status_badge_class(:pending), do: "badge-warning"
  defp status_badge_class(:unavailable), do: "badge-error"
  defp status_badge_class(_status), do: "badge-ghost"

  defp source_badge_class("stored"), do: "badge-secondary"
  defp source_badge_class("derived"), do: "badge-info"
  defp source_badge_class("runtime"), do: "badge-success"
  defp source_badge_class("ui"), do: "badge-neutral"

  defp highlight_json(json) do
    options =
      {:html_multi_themes,
       language: "json", structure: :inline, themes: @themes, default_theme: "light-dark()"}

    case Lumis.highlight(json, formatter: options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> Phoenix.HTML.html_escape(json)
    end
  end

  defp render_markdown(markdown) do
    options = [
      extension: [strikethrough: true, table: true, tasklist: true],
      syntax_highlight: @syntax_highlight
    ]

    case MDEx.to_html(markdown, options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> Phoenix.HTML.html_escape(markdown)
    end
  end
end
