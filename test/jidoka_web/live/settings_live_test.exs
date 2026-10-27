defmodule JidokaWeb.SettingsLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    original_openai_env = System.get_env("OPENAI_API_KEY")
    System.delete_env("OPENAI_API_KEY")
    Application.delete_env(:req_llm, :openai_api_key)

    on_exit(fn ->
      restore_env("OPENAI_API_KEY", original_openai_env)
      Application.delete_env(:req_llm, :openai_api_key)
    end)

    :ok
  end

  test "saves, replaces, and removes an encrypted provider key", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    assert has_element?(view, "#provider-openai", "Not configured")
    refute render(view) =~ "sk-first-key"

    view
    |> form("#provider-openai-form", %{provider: "openai", api_key: "sk-first-key"})
    |> render_submit()

    assert has_element?(view, "#provider-openai", "Configured")
    refute render(view) =~ "sk-first-key"

    view
    |> form("#provider-openai-form", %{provider: "openai", api_key: "sk-replacement"})
    |> render_submit()

    assert {:ok, "sk-replacement", :application} = ReqLLM.Keys.get(:openai)
    refute render(view) =~ "sk-replacement"

    view
    |> element("#provider-openai button", "Remove")
    |> render_click()

    assert has_element?(view, "#provider-openai", "Not configured")
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
end
