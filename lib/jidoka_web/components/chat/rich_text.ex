defmodule JidokaWeb.Chat.RichText do
  @moduledoc false
  use JidokaWeb, :html

  alias Jidoka.UI
  alias JidokaWeb.Markdown
  alias Phoenix.LiveView.JS

  @code_block ~r/(<pre(?:\s[^>]*)?>.*?<\/pre>)/s
  @card_fence "```jidoka-card"

  # Keep the card markup out of the preview, even when a chunk ends inside the opening line.
  def streaming_text(text) do
    {lines, rest} =
      Enum.split_while(String.split(text, "\n"), &(String.trim_trailing(&1) != @card_fence))

    if rest == [] and String.starts_with?(@card_fence, List.last(lines)) do
      lines |> Enum.drop(-1) |> Enum.join("\n")
    else
      Enum.join(lines, "\n")
    end
  end

  attr :text, :string, required: true

  def markdown(assigns) do
    assigns = assign(assigns, :fragments, fragments(assigns.text))

    ~H"""
    <UI.Chat.rich_content class="chat-markdown">
      <%= for fragment <- @fragments do %>
        <%= case fragment do %>
          <% {:code, html} -> %>
            <div class="jidoka-chat-code" data-chat-code>
              <div class="jidoka-chat-code__header">
                <span role="status"></span>
                <UI.Button.button variant="quiet" phx-click={JS.dispatch("jidoka:copy-code")}>
                  Copy code
                </UI.Button.button>
              </div>
              {html}
            </div>
          <% {:html, html} -> %>
            {html}
        <% end %>
      <% end %>
    </UI.Chat.rich_content>
    """
  end

  defp fragments(text) do
    case Markdown.to_html(text, render: [unsafe: false, hardbreaks: true]) do
      {:ok, html} ->
        @code_block
        |> Regex.split(html, include_captures: true, trim: true)
        |> Enum.map(fn
          "<pre" <> _ = block -> {:code, Phoenix.HTML.raw(block)}
          fragment -> {:html, Phoenix.HTML.raw(fragment)}
        end)

      {:error, _reason} ->
        [{:html, Phoenix.HTML.html_escape(text)}]
    end
  end
end
