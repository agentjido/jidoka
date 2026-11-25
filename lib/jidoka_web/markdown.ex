defmodule JidokaWeb.Markdown do
  @moduledoc false

  @lumis? Application.compile_env(:mdex_native, :syntax_highlighter) == :lumis
  @themes [light: "github_light", dark: "github_dark"]
  @highlight [
    engine: :lumis,
    opts: [formatter: {:html_multi_themes, themes: @themes, default_theme: "light-dark()"}]
  ]

  def to_html(text, opts \\ []) do
    opts = Keyword.put(opts, :extension, strikethrough: true, table: true, tasklist: true)
    opts = if @lumis?, do: Keyword.put(opts, :syntax_highlight, @highlight), else: opts
    MDEx.to_html(text, opts)
  end
end
