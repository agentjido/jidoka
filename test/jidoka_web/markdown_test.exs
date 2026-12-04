defmodule JidokaWeb.MarkdownTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaWeb.Chat.RichText
  alias JidokaWeb.Markdown

  @moduletag :unit

  test "formats tables, strikethrough and task lists" do
    assert {:ok, html} =
             Markdown.to_html("""
             ~~old~~

             | Agent | State |
             | ----- | ----- |
             | Scout | Ready |

             - [x] Confirm
             """)

    document = LazyHTML.from_fragment(html)
    assert LazyHTML.text(LazyHTML.query(document, "del")) == "old"
    assert LazyHTML.text(LazyHTML.query(document, "table td:last-child")) == "Ready"

    assert [_] =
             LazyHTML.attributes(LazyHTML.query(document, "li input[type=checkbox][checked]"))
  end

  test "renders safe chat Markdown with preserved line breaks and a code copy control" do
    text = """
    First line
    Second line

    <script>unsafe()</script>

    ```elixir
    IO.puts("ready")
    ```
    """

    document =
      (&RichText.markdown/1)
      |> render_component(text: text)
      |> LazyHTML.from_fragment()

    assert [_] = LazyHTML.attributes(LazyHTML.query(document, ".chat-markdown p br"))
    assert [] = LazyHTML.attributes(LazyHTML.query(document, "script"))

    assert [_] =
             LazyHTML.attributes(LazyHTML.query(document, "[data-chat-code] button[phx-click]"))

    assert String.trim(LazyHTML.text(LazyHTML.query(document, "[data-chat-code] pre code"))) ==
             ~s|IO.puts("ready")|
  end

  test "keeps normal streamed Markdown and hides incomplete and complete card fences" do
    assert RichText.streaming_text("Ready\nFollow up") == "Ready\nFollow up"
    assert RichText.streaming_text("Ready\n```jido") == "Ready"
    assert RichText.streaming_text("Ready\n```jidoka-card  \ncard data\n```") == "Ready"

    assert RichText.streaming_text("```elixir\n:ready\n```\nDone") ==
             "```elixir\n:ready\n```\nDone"
  end
end
