defmodule JidokaWeb.OnboardingLiveTest do
  use JidokaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Jidoka.{Accounts, Credentials}
  alias Jidoka.Accounts.{Domain, User}

  setup do
    original_detector = Application.get_env(:jidoka, :ai_connection_detector)
    original_scan = Application.get_env(:jidoka, :ai_connection_scan)

    Application.put_env(:jidoka, :ai_connection_detector, Jidoka.AIConnectionDetectorStub)
    Application.put_env(:jidoka, :ai_connection_scan, %{harnesses: [], local_llms: []})

    providers = Credentials.providers()

    original_environment =
      Map.new(providers, fn provider ->
        {provider.env_var, System.get_env(provider.env_var)}
      end)

    original_req_llm =
      Map.new(providers, fn provider ->
        key = ReqLLM.Keys.config_key(provider.id)
        {key, Application.get_env(:req_llm, key)}
      end)

    Enum.each(original_environment, fn {name, _value} -> System.delete_env(name) end)
    Enum.each(original_req_llm, fn {key, _value} -> Application.delete_env(:req_llm, key) end)

    on_exit(fn ->
      restore_app_env(:ai_connection_detector, original_detector)
      restore_app_env(:ai_connection_scan, original_scan)
      Enum.each(original_environment, fn {name, value} -> restore_system_env(name, value) end)

      Enum.each(original_req_llm, fn
        {key, nil} -> Application.delete_env(:req_llm, key)
        {key, value} -> Application.put_env(:req_llm, key, value)
      end)
    end)

    :ok
  end

  test "shows one clean connection page and requires a connection", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding")
    render_async(view)

    assert has_element?(view, "#local-ai-connections")
    assert has_element?(view, "#remote-ai-providers")
    assert has_element?(view, "#no-local-ai-connections")
    assert has_element?(view, "#finish-onboarding[disabled]")
  end

  test "finds a provider from LLMDB and saves its key", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding")
    render_async(view)

    view
    |> form("#provider-search-form", search: %{query: "Mistral"})
    |> render_change()

    assert has_element?(view, "#select-provider-mistral")

    view
    |> element("#select-provider-mistral")
    |> render_click()

    view
    |> form("#provider-key-form", connection: %{provider: "mistral", api_key: "secret-key"})
    |> render_submit()

    assert has_element?(view, "#configured-provider-mistral")
    assert has_element?(view, "#finish-onboarding:not([disabled])")
    refute render(view) =~ "secret-key"
    assert {:ok, "secret-key", :application} = ReqLLM.Keys.get(:mistral)
  end

  test "accepts a detected Harness client", %{conn: conn} do
    Application.put_env(:jidoka, :ai_connection_scan, %{
      harnesses: [
        %{
          id: :codex,
          name: "Codex",
          installed: true,
          ready: true,
          authenticated: :unknown,
          version: "codex 1.0"
        }
      ],
      local_llms: []
    })

    {:ok, view, _html} = live(conn, ~p"/onboarding")
    render_async(view)

    assert has_element?(view, "#connection-codex", "Detected")
    assert has_element?(view, "#finish-onboarding:not([disabled])")

    view
    |> element("#finish-onboarding")
    |> render_click()

    assert_redirect(view, ~p"/actors")

    [user] = Ash.read!(User, domain: Domain, authorize?: false)
    refute Accounts.onboarding_required?(user)
    assert %DateTime{} = user.onboarding_completed_at
  end

  defp restore_app_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_app_env(key, value), do: Application.put_env(:jidoka, key, value)

  defp restore_system_env(name, nil), do: System.delete_env(name)
  defp restore_system_env(name, value), do: System.put_env(name, value)
end
