defmodule JidokaWeb.ErrorJSONTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  test "renders 404" do
    assert JidokaWeb.ErrorJSON.render("404.json", %{}) == %{errors: %{detail: "Not Found"}}
  end

  test "renders 500" do
    assert JidokaWeb.ErrorJSON.render("500.json", %{}) ==
             %{errors: %{detail: "Internal Server Error"}}
  end
end
