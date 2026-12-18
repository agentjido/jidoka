defmodule JidokaWeb.OnboardingLiveTest do
  use JidokaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias AshAuthentication.Phoenix.Plug, as: AuthPlug

  @moduletag authenticated: false
  @model "openai:gpt-5-mini"
  @other_model "openai:gpt-4o-mini"

  setup do
    for key <- [:onboarding_scan_options, :onboarding_verify_options] do
      previous = Application.fetch_env(:jidoka, key)
      on_exit(fn -> restore_env(:jidoka, key, previous) end)
    end

    set_models([])
    set_probe(fn _model -> :ok end)
  end

  test "first run displays the owner entry for this authentication profile", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#onboarding-steps li[aria-current=step]", "Owner")

    if JidokaLink.authentication(:local_device?) do
      assert has_element?(view, "#owner-registration-form")
    else
      assert has_element?(view, "#owner-password-form[method=post]")
      assert has_element?(view, "#owner-password-form input[name='user[password_confirmation]']")
    end

    refute has_element?(view, "#scan-models")
    refute has_element?(view, "#operator-name-form")
    refute has_element?(view, "#operator-setup-form")
  end

  test "a visitor without an owner session stays on the owner step", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/?step=inference")
    assert has_element?(view, "#onboarding-steps li[aria-current=step]", "Owner")
    refute has_element?(view, "#operator-setup-form")
  end

  test "the owner names the Operator before choosing an inference source", %{conn: conn} do
    set_models([@model, "mistral:mistral-small-latest"])
    conn = log_in_incomplete_owner(conn)
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#onboarding-steps li[aria-current=step]", "Operator")
    assert has_element?(view, "#operator-name[value=Jido]")
    refute has_element?(view, "#operator-setup-form")

    view |> form("#operator-name-form", operator: %{name: "Desk"}) |> render_submit()
    assert_patch(view, ~p"/?step=inference")
    render_async(view)

    assert has_element?(view, "#onboarding-steps li[aria-current=step]", "Inference")
    assert has_element?(view, "#operator-source option[selected][value=openai]")
    assert has_element?(view, "#operator-model option[value='#{@model}']")
    refute has_element?(view, "#operator-model option[value='mistral:mistral-small-latest']")

    view
    |> form("#operator-setup-form", operator: %{source: "mistral"})
    |> render_change()

    assert has_element?(view, "#operator-source option[selected][value=mistral]")
    assert has_element?(view, "#operator-model option[value='mistral:mistral-small-latest']")
    refute has_element?(view, "#operator-model option[value='#{@model}']")

    {:ok, reloaded, _html} = live(conn, ~p"/")
    assert has_element?(reloaded, "#operator-name[value=Desk]")
  end

  test "the owner can set up the default name and open a private Chat", %{conn: conn} do
    set_models([@model])
    conn = log_in_incomplete_owner(conn)
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#operator-name[value=Jido]")
    view |> form("#operator-name-form") |> render_submit()
    assert_patch(view, ~p"/?step=inference")
    render_async(view)

    assert has_element?(view, "#operator-model option[selected][value='#{@model}']")

    view |> form("#operator-setup-form") |> render_submit()
    path = ~p"/chat/dm/operator"
    assert_redirect(view, path, 5_000)

    assert {:error, {:redirect, %{to: ^path}}} = live(conn, ~p"/")
    {:ok, chat, _html} = live_dm(conn)
    assert has_element?(chat, "#chat")
    assert has_element?(chat, "#chat-conversation h1", "Jido")
    assert has_element?(chat, "#chat-post textarea[name='post[text]']")
    assert has_element?(chat, "#chat-sidebar #chat-operator[aria-current=page]", "Jido")
    refute has_element?(chat, "#chat-direct-messages a")
    refute has_element?(chat, "#chat-create-room")

    chat |> form("#chat-post", post: %{text: "First prompt"}) |> render_submit()
    assert has_element?(chat, "#chat-transcript [data-chat-message]", "First prompt")
    refute has_element?(chat, "#chat-thread-root")
    assert has_element?(chat, "#chat-sidebar #chat-operator[aria-current=page]")
    chat |> element("#chat-operator") |> render_click()
    assert_patch(chat, path)

    {:ok, agent_view, _html} = live(conn, ~p"/agents")
    assert has_element?(agent_view, "#definition-operator[href='/chat/dm/operator']", "Jido")
  end

  test "a failed model leaves the name and selection available for retry", %{conn: conn} do
    test = self()
    set_models([@model, @other_model])

    set_probe(fn model ->
      send(test, {:probe, model})
      if model == @model, do: {:error, :unavailable}, else: :ok
    end)

    conn = log_in_incomplete_owner(conn)
    {:ok, view, _html} = live(conn, ~p"/")
    view |> form("#operator-name-form", operator: %{name: "Desk"}) |> render_submit()
    render_async(view)

    view
    |> form("#operator-setup-form", operator: %{model: @model})
    |> render_submit()

    render_async(view)
    assert_received {:probe, @model}
    assert has_element?(view, "#flash-error", "The model did not reply.")
    assert has_element?(view, "#operator-model option[selected][value='#{@model}']")

    view
    |> form("#operator-setup-form", operator: %{model: @other_model})
    |> render_submit()

    path = ~p"/chat/dm/operator"
    assert_redirect(view, path, 5_000)
    assert_received {:probe, @other_model}
    {:ok, chat, _html} = live_dm(conn)
    assert has_element?(chat, "#chat-conversation h1", "Desk")
    assert {:ok, %{document: %{"name" => "Desk"}}} = Jidoka.get_agent_definition("operator")
  end

  test "the owner can save a provider key when the scan finds no models", %{conn: conn} do
    config_key = ReqLLM.Keys.config_key(:mistral)
    previous = Application.fetch_env(:req_llm, config_key)
    on_exit(fn -> restore_env(:req_llm, config_key, previous) end)

    {:ok, view, _html} = live(log_in_incomplete_owner(conn), ~p"/?step=inference")
    render_async(view)
    assert has_element?(view, "#operator-no-models")
    refute has_element?(view, "#operator-setup-form")
    view |> element("#add-provider-key") |> render_click()

    key = "sample-key-for-onboarding-test"
    set_models([@model])

    logs =
      capture_log([level: :debug], fn ->
        view
        |> form("#operator-provider-form", credential: %{provider: "mistral", api_key: key})
        |> render_submit()

        render_async(view)
      end)

    refute logs =~ key
    refute has_element?(view, "input[value='#{key}']")
    refute has_element?(view, "#operator-provider-form")
    assert has_element?(view, "#operator-model option[value='#{@model}']")
  end

  test "the public setup page cannot save a provider key", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    render_hook(view, "save-credential", %{
      "credential" => %{"api_key" => "test-key", "provider" => "mistral"}
    })

    assert has_element?(view, "#flash-error", "Sign in as the owner to save a key.")
    assert {:error, :owner_required} = JidokaLink.onboarding({:providers, nil})
  end

  test "an installation that completed setup before Operator opens the original entry", %{
    conn: conn
  } do
    conn = register_and_log_in_user(conn)
    assert {:error, {:redirect, %{to: "/agents"}}} = live(conn, ~p"/")
  end

  defp log_in_incomplete_owner(conn) do
    {:ok, user} = register_incomplete_user()

    conn
    |> init_test_session(%{})
    |> AuthPlug.store_in_session(user)
  end

  defp set_models(models) do
    Application.put_env(:jidoka, :onboarding_scan_options,
      scan: %{harnesses: [], local_llms: []},
      available_models: fn _opts -> models end,
      provider_sources: %{}
    )
  end

  defp set_probe(probe) do
    Application.put_env(:jidoka, :onboarding_verify_options, probe: probe)
  end

  defp restore_env(app, key, {:ok, value}), do: Application.put_env(app, key, value)
  defp restore_env(app, key, :error), do: Application.delete_env(app, key)
end
