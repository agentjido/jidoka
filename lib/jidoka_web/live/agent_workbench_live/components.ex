defmodule JidokaWeb.AgentWorkbenchLive.Components do
  @moduledoc false

  use JidokaWeb, :html

  alias JidokaWeb.Markdown

  @themes [light: "github_light", dark: "github_dark"]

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
      <div class="chat-header mb-1 text-xs opacity-60">Agent response</div>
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
    case Markdown.to_html(markdown) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> Phoenix.HTML.html_escape(markdown)
    end
  end
end
