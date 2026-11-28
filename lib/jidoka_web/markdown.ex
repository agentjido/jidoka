defmodule JidokaWeb.Markdown do
  @moduledoc false

  @lumis? Application.compile_env(:mdex_native, :syntax_highlighter) == :lumis
  @themes [light: "github_light", dark: "github_dark"]
  @highlight [
    engine: :lumis,
    opts: [formatter: {:html_multi_themes, themes: @themes, default_theme: "light-dark()"}]
  ]

  @doc "Renders Markdown to HTML with the configured syntax highlighter."
  def to_html(text, opts \\ []) do
    opts = Keyword.put(opts, :extension, strikethrough: true, table: true, tasklist: true)
    MDEx.to_html(text, highlight(opts))
  end

  if @lumis? do
    defp highlight(opts), do: Keyword.put(opts, :syntax_highlight, @highlight)
  else
    defp highlight(opts), do: opts
  end
end
