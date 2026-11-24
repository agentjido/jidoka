defmodule JidokaWeb.OnboardingLiveTest do
  use JidokaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Jidoka.{Inference, Onboarding}

  @moduletag authenticated: false
  @model "openai:gpt-5-mini"

  defmodule NotifyingScanner do
    @behaviour Jidoka.Inference.Scanner

    @impl true
    def scan(:connections) do
      send(Application.fetch_env!(:jidoka, :onboarding_test_pid), :onboarding_scan_started)
      %{harnesses: [], local_llms: []}
    end

    def scan(:local), do: %{harnesses: [], local_llms: []}
  end

  setup do
    original = %{
      detector: Application.get_env(:jidoka, :inference_scanner),
      scan: Application.get_env(:jidoka, :inference_scan),
      scan_options: Application.get_env(:jidoka, :onboarding_scan_options),
      minimum_scan_time: Application.get_env(:jidoka, :onboarding_minimum_scan_time),
      message_delay: Application.get_env(:jidoka, :onboarding_message_delay),
      verify_options: Application.get_env(:jidoka, :onboarding_verify_options)
    }

    Application.put_env(:jidoka, :inference_scanner, Jidoka.InferenceScannerStub)
    Application.put_env(:jidoka, :inference_scan, %{harnesses: [], local_llms: []})
    set_scan_models([])
    set_probe(:ok)
    Application.put_env(:jidoka, :onboarding_minimum_scan_time, 0)
    Application.put_env(:jidoka, :onboarding_message_delay, 0)

    providers = Jidoka.inference_provider_statuses()

    original_environment =
      for %{env_var: name} <- providers,
          is_binary(name),
          into: %{},
          do: {name, System.get_env(name)}

    original_req_llm =
      Map.new(providers, fn provider ->
        key = ReqLLM.Keys.config_key(provider.id)
        {key, Application.get_env(:req_llm, key)}
      end)

    Enum.each(original_environment, fn {name, _value} -> System.delete_env(name) end)
    Enum.each(original_req_llm, fn {key, _value} -> Application.delete_env(:req_llm, key) end)

    on_exit(fn ->
      restore_app_env(:inference_scanner, original.detector)
      restore_app_env(:inference_scan, original.scan)
      restore_app_env(:onboarding_scan_options, original.scan_options)
      restore_app_env(:onboarding_minimum_scan_time, original.minimum_scan_time)
      restore_app_env(:onboarding_message_delay, original.message_delay)
      restore_app_env(:onboarding_verify_options, original.verify_options)
      Enum.each(original_environment, fn {name, value} -> restore_system_env(name, value) end)

      Enum.each(original_req_llm, fn
        {key, nil} -> Application.delete_env(:req_llm, key)
        {key, value} -> Application.put_env(:req_llm, key, value)
      end)
    end)

    :ok
  end

  test "starts with one clear action and no setup ceremony", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#start-agent-title", "Welcome to Jidoka")
    assert has_element?(view, "jidoka-cup.jidoka-start-logo[state='idle']")
    assert has_element?(view, "#start-agent-form label", "Name your first Agent")
    assert has_element?(view, "#agent-name[name='agent[name]'][value='Jido']")
    assert has_element?(view, "#start-agent-button", "Find a model")
    refute has_element?(view, "#start-agent", "Jido means automation in Japanese.")
    refute has_element?(view, "#onboarding-workbench")
    refute has_element?(view, "#onboarding", "Step 1")
    refute has_element?(view, "#onboarding", "Advanced")
  end

  test "starts the default guide and runs an honest async scan", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#start-agent-form", agent: %{name: "Ada"})
    |> render_submit()

    assert has_element?(view, "#onboarding-workbench")
    assert has_element?(view, "#guide-agent-jido", "Ada")

    assert has_element?(view, "#system-scan-running", "Scanning this system") or
             has_element?(view, "#no-model-found", "Create the local owner")

    render_async(view)

    assert has_element?(view, "#no-model-found", "Create the local owner")
    assert {:ok, snapshot} = Onboarding.snapshot()
    assert snapshot.agent_name == "Ada"
    assert snapshot.phase == :owner_required
  end

  test "holds the scan scene long enough to show the discovery sequence", %{conn: conn} do
    Application.put_env(:jidoka, :onboarding_minimum_scan_time, 300)

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    assert has_element?(view, "#system-scan-running", "Check local model servers")
    refute has_element?(view, "#no-model-found")

    Process.sleep(325)
    render(view)

    assert has_element?(view, "#no-model-found", "Create the local owner")
  end

  test "paces the scan result and next action as separate Agent messages", %{conn: conn} do
    Application.put_env(:jidoka, :onboarding_message_delay, 80)

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    refute has_element?(view, "#no-model-found")
    refute has_element?(view, "#owner-registration-card")

    Process.sleep(100)
    render(view)

    assert has_element?(view, "#no-model-found", "No compatible model found")
    assert has_element?(view, "#owner-registration-card")
  end

  test "shows the no-model path when the scan finds no compatible LLM", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    assert has_element?(view, "#no-model-found", "No compatible model found")
    assert has_element?(view, "#owner-registration-card", "Tell me who owns this Jidoka")
    refute has_element?(view, "#owner-auth-action")
    refute has_element?(view, "#compatible-models")
    refute has_element?(view, "#model-recommendation")
  end

  test "shows sanitized findings and never renders raw scan output", %{conn: conn} do
    secret = "raw-scan-secret"

    Application.put_env(:jidoka, :inference_scan, %{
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

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    assert has_element?(view, "#finding-group-harnesses", "Codex")
    assert has_element?(view, "#finding-group-harnesses", "1 coding harness detected")
    refute has_element?(view, "#onboarding", secret)
  end

  test "shows the normalized model recommendation before owner registration", %{conn: conn} do
    System.put_env("OPENAI_API_KEY", "environment-openai-key")
    embedding = "openai:text-embedding-3-small"
    image = "openai:gpt-image-1"
    set_scan_models([embedding, image, @model])

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    assert has_element?(view, "#model-choice-form[phx-submit='choose-model']")
    assert has_element?(view, "#model-choice-select option[value='#{@model}'][selected]")
    refute has_element?(view, "#model-choice-select option[value='#{embedding}']")
    refute has_element?(view, "#model-choice-select option[value='#{image}']")
    assert has_element?(view, "#model-choice-details", "Recommended")
    assert has_element?(view, "#model-choice-details", "OpenAI")
    assert has_element?(view, "#model-choice-details", "Environment")
    assert has_element?(view, "#finding-group-providers", "Process environment")
    assert has_element?(view, "#use-selected-model", "Use this model")
    refute has_element?(view, "#provider-key-form")
  end

  test "chooses another local model from the final model picker", %{conn: conn} do
    recommended = "ollama:qwen3:8b"
    alternative = "ollama:llama3.2:latest"

    Application.put_env(:jidoka, :inference_scan, %{
      harnesses: [],
      local_llms: [
        %{id: :ollama, ready: true, models: ["qwen3:8b", "llama3.2:latest"]}
      ]
    })

    set_scan_models([])

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    refute has_element?(view, "#model-select-ollama")
    assert has_element?(view, "#model-choice-select option[value='#{recommended}'][selected]")
    assert has_element?(view, "#model-choice-select option[value='#{alternative}']")

    view
    |> element("#finding-details-local-models > summary")
    |> render_click()

    assert has_element?(view, "#finding-details-local-models[open]", "final picker")

    view
    |> form("#model-choice-form", model: alternative)
    |> render_change()

    assert has_element?(view, "#model-choice-select option[value='#{alternative}'][selected]")
    assert has_element?(view, "#model-choice-details", "Ollama")
    assert has_element?(view, "#model-choice-details", "Local model server")
    assert has_element?(view, "#finding-details-local-models[open]")

    assert {:ok, snapshot} = Onboarding.snapshot()
    assert snapshot.phase == :owner_required
    assert snapshot.connection.model == recommended
    refute snapshot.connection_confirmed_at

    view
    |> form("#model-choice-form", model: alternative)
    |> render_submit()

    assert has_element?(view, "#model-recommendation", alternative)
    assert has_element?(view, "#owner-registration-card")
    assert {:ok, snapshot} = Onboarding.snapshot()
    assert snapshot.connection.model == alternative
    assert %DateTime{} = snapshot.connection_confirmed_at
  end

  test "confirms one model and shows the local owner claim", %{conn: conn} do
    System.put_env("OPENAI_API_KEY", "environment-openai-key")
    set_scan_models([@model])

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    view
    |> form("#model-choice-form", model: @model)
    |> render_submit()

    assert has_element?(view, "#owner-registration-card", "Tell me who owns this Jidoka")
    assert has_element?(view, "#owner-registration-form[action='/auth/local-device/claim']")
    assert has_element?(view, "#owner-registration-form input[type='text']")
    assert has_element?(view, "#owner-registration-form input[type='email']")
    refute has_element?(view, "#owner-registration-form input[type='password']")
    assert has_element?(view, "#claim-local-owner", "Continue on this device")
    assert has_element?(view, "#owner-registration-card", "No email will be sent")
    assert {:ok, nil} = Jidoka.Accounts.owner()
    assert {:ok, snapshot} = Onboarding.snapshot()
    assert snapshot.connection_confirmed_at
    assert Ash.read!(Jidoka.Chat.Room, authorize?: false) == []
  end

  test "directs an existing local owner to sign in", %{conn: conn} do
    assert {:ok, _owner} = JidokaWeb.ConnCase.register_incomplete_user()
    set_scan_models([@model])

    {:ok, view, _html} = live(conn, ~p"/")
    start_agent(view)
    render_async(view)

    view
    |> form("#model-choice-form", model: @model)
    |> render_submit()

    assert has_element?(view, "#owner-auth-action", "An owner account already exists")
    assert has_element?(view, "#owner-sign-in[href='/sign-in']", "Sign in")
    refute has_element?(view, "#owner-registration-card")
  end

  test "does not verify an ownerless provisioning state before the local claim", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Jido")
    assert {:ok, snapshot} = Onboarding.record_scan(connection(@model))
    assert {:ok, _snapshot} = Onboarding.confirm_connection(snapshot.connection)

    set_probe({:error, :rate_limited})
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#owner-registration-card")
    refute has_element?(view, "#workflow-error")
  end

  test "rebuilds all model choices after an unconfirmed remount", %{conn: conn} do
    alternative = "anthropic:claude-fable-5"
    set_scan_models([@model, alternative])
    assert :ok = prepare_selected_model("Resume", @model)

    {:ok, view, _html} = live(conn, ~p"/")
    render_async(view)

    assert has_element?(view, "#model-choice-select option[value='#{@model}'][selected]")
    assert has_element?(view, "#model-choice-select option[value='#{alternative}']")
    assert has_element?(view, "#use-selected-model", "Use this model")
    assert has_element?(view, "#system-scan-findings")
  end

  test "resumes a scan that was interrupted after the guide started", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Resume")

    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#system-scan-running")

    render_async(view)

    assert has_element?(view, "#guide-agent-jido", "Resume")
    assert has_element?(view, "#no-model-found")
  end

  test "shows a stable scan error and retries without losing the agent name", %{conn: conn} do
    Application.put_env(:jidoka, :inference_scan, :invalid_raw_scan)

    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> form("#start-agent-form", agent: %{name: "Retry"})
    |> render_submit()

    render_async(view)

    assert has_element?(view, "#workflow-error", "could not finish")
    assert has_element?(view, "#retry-system-scan")

    Application.put_env(:jidoka, :inference_scan, %{harnesses: [], local_llms: []})
    view |> element("#retry-system-scan") |> render_click()
    render_async(view)

    assert has_element?(view, "#guide-agent-jido", "Retry")
    assert has_element?(view, "#no-model-found")
  end

  test "does not scan before the durable onboarding workflow starts", %{conn: conn} do
    Application.put_env(:jidoka, :inference_scanner, NotifyingScanner)
    Application.put_env(:jidoka, :onboarding_test_pid, self())
    on_exit(fn -> Application.delete_env(:jidoka, :onboarding_test_pid) end)

    {:ok, view, _html} = live(conn, ~p"/")

    render_hook(view, "retry-scan", %{})

    refute_receive :onboarding_scan_started, 100
    assert has_element?(view, "#start-agent")
    refute has_element?(view, "#start-agent-error")
  end

  test "lets only the signed-in owner enter an encrypted provider key", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Jido")
    assert {:ok, _snapshot} = Onboarding.record_scan(nil)
    conn = log_in_incomplete_owner(conn)

    {:ok, view, _html} = live(conn, ~p"/")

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

  test "an owner can rescan local models from provider setup", %{conn: conn} do
    assert :ok = prepare_selected_model("Local", @model)
    conn = log_in_incomplete_owner(conn)
    set_scan_models([@model])
    set_probe({:error, :unavailable})
    {:ok, view, _html} = live(conn, ~p"/")
    render_async(view)
    view |> form("#model-choice-form", model: @model) |> render_submit()
    render_async(view, 10_000)
    view |> element("#change-provider") |> render_click()
    assert has_element?(view, "#rescan-local-models")
    view |> element("#rescan-local-models") |> render_click()
    render_async(view, 10_000)
    assert has_element?(view, "#model-choice-form")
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
    {:ok, view, _html} = live(conn, ~p"/")

    render_hook(view, "save-provider", %{
      "connection" => %{"provider" => "mistral", "api_key" => "must-not-save"}
    })

    assert has_element?(view, "#flash-error", "The owner must sign in")
    assert {:error, _reason} = ReqLLM.Keys.get(:mistral)
  end

  test "the owner can import all environment keys into the vault", %{conn: conn} do
    key = "environment-openai-import"
    System.put_env("OPENAI_API_KEY", key)
    assert :ok = prepare_selected_model("Vault", @model)
    conn = log_in_incomplete_owner(conn)
    set_scan_models([@model])

    {:ok, view, _html} = live(conn, ~p"/")
    render_async(view)

    assert has_element?(view, "#import-environment-keys", "Save keys to vault")
    view |> element("#import-environment-keys") |> render_click()

    assert has_element?(view, "#model-recommendation", "Imported 1 key")

    System.delete_env("OPENAI_API_KEY")
    assert :ok = Inference.sync_credentials()
    assert {:ok, ^key, :application} = ReqLLM.Keys.get(:openai)
  end

  test "completed setup sends the first-run entry to the product", %{conn: conn} do
    conn = JidokaWeb.ConnCase.register_and_log_in_user(conn)

    assert {:error, {:redirect, %{to: path}}} = live(conn, ~p"/")
    assert path == ~p"/agents"
  end

  test "the guided shell includes the rail and focused chat", %{conn: conn} do
    assert {:ok, _snapshot} = Onboarding.start("Jido")
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#onboarding-agent-rail")
    assert has_element?(view, "#onboarding-conversation-pane")
    refute has_element?(view, "#onboarding-workspace")
    refute has_element?(view, "#onboarding-send-button")
  end

  defp start_agent(view) do
    view
    |> form("#start-agent-form", agent: %{name: "Jido"})
    |> render_submit()
  end

  defp prepare_selected_model(name, model) do
    with {:ok, _snapshot} <- Onboarding.start(name),
         {:ok, _snapshot} <- Onboarding.record_scan(connection(model)) do
      :ok
    end
  end

  defp connection(model) do
    %{
      source: :environment,
      provider: model |> String.split(":", parts: 2) |> hd(),
      model: model
    }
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
      provider_sources: %{},
      http_post: fn _url, _opts ->
        {:ok, %{status: 200, body: %{"capabilities" => ["completion", "tools"]}}}
      end
    )
  end

  defp set_probe(result) do
    Application.put_env(:jidoka, :onboarding_verify_options, probe: fn _model -> result end)
  end

  defp restore_app_env(key, nil), do: Application.delete_env(:jidoka, key)
  defp restore_app_env(key, value), do: Application.put_env(:jidoka, key, value)

  defp restore_system_env(name, nil), do: System.delete_env(name)
  defp restore_system_env(name, value), do: System.put_env(name, value)
end
