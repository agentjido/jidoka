defmodule JidokaWeb.AuthConfirmationUnitTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaWeb.AuthConfirmationLive
  alias Phoenix.LiveView.Socket

  @moduletag :unit

  test "the magic link page posts its token to the magic link strategy" do
    {:ok, socket} =
      AuthConfirmationLive.mount(%{"token" => "one-time"}, %{}, socket(:magic_link))

    document = render(socket)
    form = LazyHTML.query_by_id(document, "magic-link-confirm")

    assert LazyHTML.attribute(form, "action") == ["/auth/user/magic_link"]
    assert LazyHTML.attribute(form, "method") == ["post"]

    assert LazyHTML.attribute(LazyHTML.query(form, "input[name='user[token]']"), "value") ==
             ["one-time"]

    assert LazyHTML.text(LazyHTML.query_by_id(document, "auth-heading")) =~ "Sign in"
  end

  test "the sign-out page confirms with a delete request to the session path" do
    session = %{"jidoka_prefix" => "/tools", "sign_out_path" => "/tools/sign-out"}
    {:ok, socket} = AuthConfirmationLive.mount(%{}, session, socket(:sign_out))

    document = render(socket)
    form = LazyHTML.query_by_id(document, "sign-out-confirm")

    assert LazyHTML.attribute(form, "action") == ["/tools/sign-out"]

    assert LazyHTML.attribute(LazyHTML.query(form, "input[name='_method']"), "value") == [
             "delete"
           ]

    assert LazyHTML.text(LazyHTML.query_by_id(document, "auth-heading")) =~ "Sign out"
    assert Enum.empty?(LazyHTML.query_by_id(document, "magic-link-confirm"))
  end

  defp render(socket) do
    html = render_component(&AuthConfirmationLive.render/1, socket.assigns)
    LazyHTML.from_fragment(html)
  end

  defp socket(action) do
    %Socket{
      private: %{live_temp: %{}},
      assigns: %{__changed__: %{}, flash: %{}, live_action: action}
    }
  end
end
