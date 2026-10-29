defmodule JidokaWeb.SettingsLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    original_detector = Application.get_env(:jidoka, :ai_connection_detector)
    original_scan = Application.get_env(:jidoka, :ai_connection_scan)
    original_openai_env = System.get_env("OPENAI_API_KEY")

    Application.put_env(:jidoka, :ai_connection_detector, Jidoka.AIConnectionDetectorStub)
    Application.put_env(:jidoka, :ai_connection_scan, %{harnesses: [], local_llms: []})
    System.delete_env("OPENAI_API_KEY")
    Application.delete_env(:req_llm, :openai_api_key)

    on_exit(fn ->
      restore_app_env(:ai_connection_detector, original_detector)
      restore_app_env(:ai_connection_scan, original_scan)
      restore_env("OPENAI_API_KEY", original_openai_env)
      Application.delete_env(:req_llm, :openai_api_key)
    end)

    :ok
  end

  test "always surfaces Ollama and LM Studio", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    render_async(view)

    assert has_element?(view, "#utility-profile")
    refute has_element?(view, "a[href='/actions']")
    refute has_element?(view, "a[href='/system']")
    assert has_element?(view, "#local-model-ollama", "Ollama")
    assert has_element?(view, "#local-model-ollama", "Not running")
    assert has_element?(view, "#local-model-lmstudio", "LM Studio")
    assert has_element?(view, "#local-model-lmstudio", "Not running")
  end

  test "shows models from a detected local server", %{conn: conn} do
    Application.put_env(:jidoka, :ai_connection_scan, %{
      harnesses: [],
      local_llms: [
        %{id: :ollama, name: "Ollama", ready: true, models: ["qwen3", "llama3.2"]}
      ]
    })

    {:ok, view, _html} = live(conn, ~p"/settings")
    render_async(view)

    assert has_element?(view, "#local-model-ollama", "Ready")
    assert has_element?(view, "#local-model-ollama", "qwen3")
    assert has_element?(view, "#local-model-ollama", "llama3.2")
    assert has_element?(view, "#local-model-lmstudio", "Not running")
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

  defp restore_app_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_app_env(key, value), do: Application.put_env(:jidoka, key, value)
end
