defmodule JidokaWeb.ChatPreviewLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @tag authenticated: false
  test "the component preview is available without an owner", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/dev/chat-components")

    assert has_element?(view, "#chat-component-preview")
  end
end
