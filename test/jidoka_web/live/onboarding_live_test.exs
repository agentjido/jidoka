defmodule JidokaWeb.OnboardingLiveTest do
  use JidokaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Jidoka.{Credentials, Onboarding}

  @moduletag authenticated: false
  @model "openai:gpt-5-mini"

  setup do
    original = %{
      detector: Application.get_env(:jidoka, :ai_connection_detector),
      scan: Application.get_env(:jidoka, :ai_connection_scan),
      scan_options: Application.get_env(:jidoka, :onboarding_scan_options),
      verify_options: Application.get_env(:jidoka, :onboarding_verify_options)
    }

    Application.put_env(:jidoka, :ai_connection_detector, Jidoka.AIConnectionDetectorStub)
    Application.put_env(:jidoka, :ai_connection_scan, %{harnesses: [], local_llms: []})
    set_scan_models([])
    set_probe(:ok)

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
      restore_app_env(:ai_connection_detector, original.detector)
      restore_app_env(:ai_connection_scan, original.scan)
      restore_app_env(:onboarding_scan_options, original.scan_options)
      restore_app_env(:onboarding_verify_options, original.verify_options)
      Enum.each(original_environment, fn {name, value} -> restore_system_env(name, value) end)

      Enum.each(original_req_llm, fn
        {key, nil} -> Application.delete_env(:req_llm, key)
        {key, value} -> Application.put_env(:req_llm, key, value)
      end)
    end)

    :ok
  end

  test "starts with one name question and no setup ceremony", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding")

    assert has_element?(view, "#start-agent-title", "Start your agent")
    assert has_element?(view, "#agent-name-explanation", "Jido means automation in Japanese.")

    assert has_element?(
             view,
             "#start-agent-form input[name='agent[name]'][value='Jido'][autofocus]"
           )

    assert has_element?(view, "#start-agent-button", "Start agent")
    refute has_element?(view, "#onboarding-workbench")
    refute has_element?(view, "#onboarding", "Step 1")
    refute has_element?(view, "#onboarding", "Advanced")
  end

  test "starts the named guide and runs an honest async scan", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding")

    view
    |> form("#start-agent-form", agent: %{name: "Ada"})
    |> render_submit()

    assert has_element?(view, "#onboarding-workbench")
    assert has_element?(view, "#guide-agent-jido", "Ada")
    assert has_element?(view, "#system-scan-running", "Scanning this system")
    assert has_element?(view, ".jidoka-guide-composer input[disabled]")

    render_async(view)

    assert has_element?(view, "#owner-access-required", "Register owner")
    assert {:ok, snapshot} = Onboarding.snapshot()
    assert snapshot.agent_name == "Ada"
    assert snapshot.phase == :owner_required
  end

  test "shows sanitized findings and never renders raw scan output", %{conn: conn} do
    secret = "raw-scan-secret"

    Application.put_env(:jidoka, :ai_connection_scan, %{
      harnesses: [
        %{
          id: :codex,
          name: secret,
          installed: true,
          ready: true,
          authenticated: :unknown,
          version: secret
        }
      ],
      local_llms: []
    })

    {:ok, view, _html} = live(conn, ~p"/onboarding")
    start_agent(view)
    render_async(view)

    assert has_element?(view, "#finding-group-harnesses", "Codex")
    assert has_element?(view, "#finding-group-harnesses", "1 coding harness detected")
    refute has_element?(view, "#onboarding", secret)
  end

  test "shows the normalized model recommendation before owner registration", %{conn: conn} do
    set_scan_models([@model])

    {:ok, view, _html} = live(conn, ~p"/onboarding")
    start_agent(view)
    render_async(view)

    assert has_element?(view, "#model-recommendation", "recommend this compatible model")
    assert has_element?(view, "#model-recommendation", @model)
    assert has_element?(view, "#owner-auth-action[href='/register']", "Register owner")
    refute has_element?(view, "#provider-key-form")
  end

  test "resumes a scan that was interrupted after the guide started", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Resume")

    {:ok, view, _html} = live(conn, ~p"/onboarding")
    assert has_element?(view, "#system-scan-running")

    render_async(view)

    assert has_element?(view, "#guide-agent-jido", "Resume")
    assert has_element?(view, "#owner-access-required")
  end

  test "shows a stable scan error and retries without losing the agent name", %{conn: conn} do
    Application.put_env(:jidoka, :ai_connection_scan, :invalid_raw_scan)

    {:ok, view, _html} = live(conn, ~p"/onboarding")

    view
    |> form("#start-agent-form", agent: %{name: "Retry"})
    |> render_submit()

    render_async(view)

    assert has_element?(view, "#workflow-error", "could not finish")
    assert has_element?(view, "#retry-system-scan")

    Application.put_env(:jidoka, :ai_connection_scan, %{harnesses: [], local_llms: []})
    view |> element("#retry-system-scan") |> render_click()
    render_async(view)

    assert has_element?(view, "#guide-agent-jido", "Retry")
    assert has_element?(view, "#owner-access-required")
  end

  test "lets only the signed-in owner enter an encrypted provider key", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Jido")
    assert {:ok, _snapshot} = Onboarding.record_scan(nil)
    conn = log_in_incomplete_owner(conn)

    {:ok, view, _html} = live(conn, ~p"/onboarding")

    view
    |> form("#provider-search-form", search: %{query: "Mistral"})
    |> render_change()

    assert has_element?(view, "#select-provider-mistral")

    view
    |> element("#select-provider-mistral")
    |> render_click()

    assert has_element?(view, "#save-provider-button", "Save and continue")

    logs =
      capture_log([level: :debug], fn ->
        view
        |> form("#provider-key-form",
          connection: %{provider: "mistral", api_key: "secret-key"}
        )
        |> render_submit()
      end)

    render_async(view)

    refute logs =~ "secret-key"
    refute has_element?(view, "#onboarding", "secret-key")
    assert {:ok, "secret-key", :application} = ReqLLM.Keys.get(:mistral)
    assert has_element?(view, "#model-connection-required")
  end

  test "Phoenix filters provider secrets from logged parameters" do
    secret = "unique-filter-secret"

    filtered =
      Phoenix.Logger.filter_values(%{
        "connection" => %{"api_key" => secret, "provider" => "mistral"}
      })

    refute inspect(filtered) =~ secret
  end

  test "a public client cannot submit a provider key event", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/onboarding")

    render_hook(view, "save-provider", %{
      "connection" => %{"provider" => "mistral", "api_key" => "must-not-save"}
    })

    assert has_element?(view, "#flash-error", "The owner must sign in")
    assert {:error, _reason} = ReqLLM.Keys.get(:mistral)
  end

  test "retries a failed bounded probe and hands off to Jido", %{conn: conn} do
    assert :ok = prepare_selected_model("Anchor", @model)
    conn = log_in_incomplete_owner(conn)
    set_probe({:error, :rate_limited})

    {:ok, view, _html} = live(conn, ~p"/onboarding")
    render_async(view)

    assert has_element?(view, "#workflow-error", "rate limited")
    assert has_element?(view, "#retry-connection")
    assert has_element?(view, "#change-provider", "Choose another provider")

    set_probe(:ok)
    view |> element("#retry-connection") |> render_click()

    assert_redirect(view, ~p"/actors/jido", 2_000)
    assert {:ok, actor} = Jidoka.get_actor("jido")
    assert actor.name == "Anchor"
  end

  test "completed setup cannot reopen onboarding", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/onboarding")
    assert path == ~p"/actors"
  end

  test "the guided shell includes responsive rail, chat, and workspace regions", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Jido")
    {:ok, view, _html} = live(conn, ~p"/onboarding")

    assert has_element?(view, "#onboarding-agent-rail")
    assert has_element?(view, "#onboarding-conversation-pane")
    assert has_element?(view, "#onboarding-workspace")
    assert has_element?(view, "#onboarding-send-button[disabled]")
  end

  defp start_agent(view) do
    view
    |> form("#start-agent-form", agent: %{name: "Jido"})
    |> render_submit()
  end

  defp prepare_selected_model(name, model) do
    with {:ok, _snapshot} <- Onboarding.start(name),
         {:ok, _snapshot} <-
           Onboarding.record_scan(%{
             source: :environment,
             provider: model |> String.split(":", parts: 2) |> hd(),
             model: model
           }) do
      :ok
    end
  end

  defp log_in_incomplete_owner(conn) do
    {:ok, user} = JidokaWeb.ConnCase.register_incomplete_user()

    conn
    |> init_test_session(%{})
    |> AshAuthentication.Phoenix.Plug.store_in_session(user)
  end

  defp set_scan_models(models) do
    Application.put_env(:jidoka, :onboarding_scan_options,
      available_models: fn _opts -> models end,
      model_aliases: %{capable: @model},
      provider_sources: %{}
    )
  end

  defp set_probe(result) do
    Application.put_env(:jidoka, :onboarding_verify_options,
      available_models: fn _opts -> [@model] end,
      probe: fn _model -> result end
    )
  end

  defp restore_app_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_app_env(key, value), do: Application.put_env(:jidoka, key, value)

  defp restore_system_env(name, nil), do: System.delete_env(name)
  defp restore_system_env(name, value), do: System.put_env(name, value)
end
