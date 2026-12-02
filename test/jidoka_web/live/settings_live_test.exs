defmodule JidokaWeb.SettingsLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  setup do
    original_detector = Application.get_env(:jidoka, :inference_scanner)
    original_local_models = Application.get_env(:jidoka, :inference_local_models)
    original_openai_env = System.get_env("OPENAI_API_KEY")

    Application.put_env(:jidoka, :inference_scanner, Jidoka.InferenceScannerStub)
    Application.put_env(:jidoka, :inference_local_models, [])
    System.delete_env("OPENAI_API_KEY")
    Application.delete_env(:req_llm, :openai_api_key)

    on_exit(fn ->
      restore_app_env(:inference_scanner, original_detector)
      restore_app_env(:inference_local_models, original_local_models)
      restore_env("OPENAI_API_KEY", original_openai_env)
      Application.delete_env(:req_llm, :openai_api_key)
    end)

    :ok
  end

  test "always surfaces Ollama and LM Studio", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    render_async(view)

    assert has_element?(view, "#utility-profile")
    assert has_element?(view, "a[href='/actions']", "Actions")
    assert has_element?(view, "a[href='/system']", "System")
    assert has_element?(view, "#local-model-ollama", "Ollama")
    assert has_element?(view, "#local-model-ollama", "Not running")
    assert has_element?(view, "#local-model-lmstudio", "LM Studio")
    assert has_element?(view, "#local-model-lmstudio", "Not running")
  end

  test "the owner can enable and disable the Operator schedule", %{conn: conn} do
    assert {:ok, _operator} = Jidoka.Agents.install_operator("The Operator", "openai:gpt-4o-mini")
    assert {:ok, view, _html} = live(conn, ~p"/settings")
    selector = ~s(#agent-schedule-list button[phx-value-agent="operator"])

    assert has_element?(view, selector, "Enable")
    view |> element(selector, "Enable") |> render_click()
    assert has_element?(view, selector, "Disable")
    assert has_element?(view, "#agent-schedule-list a", "Open scheduled Chat")

    view |> element(selector, "Disable") |> render_click()
    assert has_element?(view, selector, "Enable")
  end

  test "issues a credential once and revokes it from Settings", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#link-credential-form",
      link_credential: %{
        label: "Standalone client",
        transport: "mcp",
        grants: "agents.create settings-fixture"
      }
    )
    |> render_submit()

    assert has_element?(view, "#issued-link-credential code")
    assert has_element?(view, "#link-credential-list article", "Standalone client")
    view |> element("#issued-link-credential button", "Hide") |> render_click()
    refute has_element?(view, "#issued-link-credential")

    view |> element("#link-credential-list button", "Revoke") |> render_click()
    assert has_element?(view, "#link-credential-list article", "Revoked")
    refute has_element?(view, "#link-credential-list button", "Revoke")
  end

  test "refreshes the local server list with local detection", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")
    render_async(view)
    assert has_element?(view, "#local-model-ollama", "Not running")

    Application.put_env(:jidoka, :inference_local_models, [
      %{id: :ollama, name: "Ollama", ready: true, models: ["qwen3", "llama3.2"]}
    ])

    view |> element("#rescan-local-models") |> render_click()
    render_async(view)

    assert has_element?(view, "#local-model-ollama", "Ready")
    assert has_element?(view, "#local-model-ollama", "qwen3")
    assert has_element?(view, "#local-model-ollama", "llama3.2")
    assert has_element?(view, "#local-model-lmstudio", "Not running")
  end

  test "saves, updates, and removes multiple model aliases", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/settings")

    view
    |> form("#model-alias-form", model_alias: %{name: "quick-chat", model: "ollama:qwen3:8b"})
    |> render_submit()

    view
    |> form("#model-alias-form",
      model_alias: %{name: "search", model: "openai:text-embedding-3-small"}
    )
    |> render_submit()

    assert has_element?(view, "#model_aliases-quick-chat", "ollama:qwen3:8b")
    assert has_element?(view, "#model_aliases-search", "openai:text-embedding-3-small")

    view
    |> form("#model-alias-form", model_alias: %{name: "quick-chat", model: "openai:gpt-5-mini"})
    |> render_submit()

    assert has_element?(view, "#model_aliases-quick-chat", "openai:gpt-5-mini")
    refute has_element?(view, "#model_aliases-quick-chat", "ollama:qwen3:8b")

    view |> element("#model_aliases-search button") |> render_click()
    refute has_element?(view, "#model_aliases-search")

    assert {:ok, %{"quick-chat" => "openai:gpt-5-mini"}} = Jidoka.inference_model_aliases()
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

    assert [api_key: "sk-replacement"] =
             Jidoka.Inference.Credentials.request_options("openai:gpt-5-mini", [])

    refute render(view) =~ "sk-replacement"

    view
    |> element("#provider-openai button", "Remove")
    |> render_click()

    assert has_element?(view, "#provider-openai", "Not configured")
  end

  test "lists an environment key for a catalog gateway and makes its models available", %{
    conn: conn
  } do
    env = Map.take(System.get_env(), ["LLM_API_KEY", "LLMAPI_API_KEY"])

    on_exit(fn ->
      for name <- ["LLM_API_KEY", "LLMAPI_API_KEY"], do: restore_env(name, env[name])
    end)

    System.delete_env("LLM_API_KEY")
    System.put_env("LLMAPI_API_KEY", "catalog-gateway-test-key")

    {:ok, view, html} = live(conn, ~p"/settings")

    assert has_element?(view, "#provider-llmapi", "Environment override")
    assert has_element?(view, "#provider-llmapi", "LLMAPI_API_KEY")
    refute has_element?(view, "#provider-llmapi-form")
    refute html =~ "catalog-gateway-test-key"

    assert "llmapi:gpt-4o-mini" in Jidoka.Inference.available_models()
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)

  defp restore_app_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_app_env(key, value), do: Application.put_env(:jidoka, key, value)
end
