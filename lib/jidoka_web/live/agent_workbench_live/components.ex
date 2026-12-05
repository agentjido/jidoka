defmodule JidokaWeb.AgentWorkbenchLive.Components do
  @moduledoc false

  use JidokaWeb, :html

  alias Jidoka.UI

  @themes [light: "github_light", dark: "github_dark"]

  attr :status, :atom, required: true

  def status_badge(assigns) do
    ~H"""
    <UI.Badge.badge tone={status_tone(@status)} data-status={@status}>
      {String.capitalize(to_string(@status))}
    </UI.Badge.badge>
    """
  end

  attr :source, :string, required: true, values: ~w(stored derived runtime ui)

  def source_badge(assigns) do
    ~H"""
    <UI.Badge.badge tone={source_tone(@source)} dot={false} data-source={@source}>
      {@source}
    </UI.Badge.badge>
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
    <section id={@id} class="jidoka-stack" aria-labelledby={@id <> "-title"}>
      <header class="jidoka-settings-section__header">
        <div>
          <h3 id={@id <> "-title"}>{@title}</h3>
          <p>{@description}</p>
        </div>
        <.source_badge source={@source} />
      </header>
      <pre class="jidoka-code jidoka-json"><code translate="no" tabindex="0">{@highlighted_json}</code></pre>
    </section>
    """
  end

  attr :id, :string, default: nil
  attr :title, :string, required: true

  def empty_state(assigns) do
    ~H"""
    <UI.Feedback.empty_state id={@id} title={@title} variant="inline" />
    """
  end

  defp status_tone(:running), do: "success"
  defp status_tone(:pending), do: "warning"
  defp status_tone(:unavailable), do: "danger"
  defp status_tone(_status), do: "neutral"

  defp source_tone("stored"), do: "info"
  defp source_tone("derived"), do: "neutral"
  defp source_tone("runtime"), do: "success"
  defp source_tone("ui"), do: "neutral"

  defp highlight_json(json) do
    options =
      {:html_multi_themes,
       language: "json", structure: :inline, themes: @themes, default_theme: "light-dark()"}

    case Lumis.highlight(json, formatter: options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _reason} -> Phoenix.HTML.html_escape(json)
    end
  end
end
