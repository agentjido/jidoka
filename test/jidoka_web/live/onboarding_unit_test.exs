defmodule JidokaWeb.OnboardingUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
  alias JidokaWeb.OnboardingLive, as: Onboarding
  alias Phoenix.LiveView.Socket

  @moduletag :unit
  @owner %{id: "owner"}

  setup_all do
    :ok = Mimic.copy(Link)
  end

  test "keeps an unsigned visitor on the local owner step" do
    expect(Link, :onboarding, fn {:status, nil} ->
      {:ok,
       %{completed?: false, owner?: false, owner_registered?: false, default_name: "Operator"}}
    end)

    stub(Link, :authentication, fn
      :local_device? -> true
      {:password_form, :sign_in} -> %{path: "/auth/user/password/sign_in"}
      :sign_in_path -> "/sign-in"
    end)

    {:ok, socket} = Onboarding.mount(%{}, %{}, socket(nil))
    {:noreply, owner_step} = Onboarding.handle_params(%{"step" => "inference"}, "/", socket)
    document = render(owner_step)

    assert exists?(document, "#onboarding-step-owner[aria-current=step]")
    assert exists?(document, "#owner-registration-form[action='/tools/auth/local-device/claim']")
    refute exists?(document, "#operator-setup-form")

    failed = event(owner_step, "finish", %{"operator" => %{"model" => "local:reviewer"}})
    assert text(render(failed), "#flash-error") =~ "Sign in and select a model"
  end

  test "takes the owner from the name form to model selection and retains a valid selection" do
    name = mount_owner()
    {:noreply, name} = Onboarding.handle_params(%{}, "/", name)
    assert exists?(render(name), "#operator-name[value=Operator]")

    params = %{"operator" => %{"name" => "Review Operator"}}

    expect(Link, :onboarding, fn {:put_name, @owner, "Review Operator"} ->
      {:ok, "Review Operator"}
    end)

    saved = event(name, "save-name", params)
    assert {:live, :patch, %{to: "/tools/?step=inference"}} = saved.redirected

    {:noreply, inference} =
      Onboarding.handle_params(%{"step" => "inference"}, "/", %{saved | redirected: nil})

    models = [
      model("local", "one", :local, "Local"),
      model("local", "two", :local, "Local"),
      model("cli", "text", :harness, "CLI"),
      model("hosted", "text", :environment, "Hosted"),
      model("stored", "text", :stored, "Stored")
    ]

    scan = {:ok, {:ok, %{models: models, recommended_model: "hosted:text"}}}
    {:noreply, ready} = Onboarding.handle_async(:scan, scan, inference)
    document = render(ready)
    assert exists?(document, "#operator-source option[value=hosted][selected]")
    assert exists?(document, "#operator-model option[value='hosted:text'][selected]")
    assert exists?(document, "#operator-source optgroup[label='Local server']")
    assert exists?(document, "#operator-source optgroup[label='Agent CLI']")
    assert exists?(document, "#operator-source optgroup[label='Saved key']")

    local = event(ready, "change-inference", %{"operator" => %{"source" => "local"}})
    assert exists?(render(local), "#operator-model option[value='local:one'][selected]")

    selected =
      event(local, "change-inference", %{
        "operator" => %{"source" => "local", "model" => "local:two"}
      })

    assert {:noreply, rescanned} = Onboarding.handle_async(:scan, scan, selected)
    assert exists?(render(rescanned), "#operator-model option[value='local:two'][selected]")

    {:noreply, failed} = Onboarding.handle_async(:scan, {:exit, :unavailable}, ready)
    assert exists?(render(failed), "#operator-scan-error")
    refute exists?(render(failed), "#operator-setup-form")
  end

  test "keeps credentials private on save failure and preserves the setup after a model error" do
    socket = mount_owner()
    {:noreply, inference} = Onboarding.handle_params(%{"step" => "inference"}, "/", socket)
    form = event(inference, "add-credential", %{})
    assert exists?(render(form), "#operator-provider-form input[type=password]")

    expect(Link, :onboarding, fn {:put_credential, @owner, "openai", "test-key"} ->
      {:error, :empty_api_key}
    end)

    failed =
      event(form, "save-credential", %{
        "credential" => %{"provider" => "openai", "api_key" => "test-key"}
      })

    document = render(failed)
    assert text(document, "#flash-error") =~ "Enter an API key."
    assert exists?(document, "#operator-provider-form option[value=openai][selected]")
    refute exists?(document, "#operator-provider-form input[value='test-key']")
    refute exists?(render(event(failed, "cancel-credential", %{})), "#operator-provider-form")

    model = model("local", "one", :local, "Local")

    {:noreply, ready} =
      Onboarding.handle_async(
        :scan,
        {:ok, {:ok, %{models: [model], recommended_model: model.id}}},
        inference
      )

    invalid = event(ready, "finish", %{"operator" => %{"model" => "removed"}})
    assert text(render(invalid), "#flash-error") =~ "Select a model from the list."

    for {result, error_text} <- [
          {{:ok, {:error, :timeout}}, "took too long"},
          {{:ok, {:error, :incompatible_model}}, "reply with text"},
          {{:exit, :failure}, "did not reply"}
        ] do
      {:noreply, failed} = Onboarding.handle_async(:finish, result, ready)
      document = render(failed)
      assert text(document, "#flash-error") =~ error_text
      assert exists?(document, "#operator-model option[value='local:one'][selected]")
      refute exists?(document, "#finish-operator-setup[disabled]")
    end

    assert {:noreply, completed} =
             Onboarding.handle_async(:finish, {:ok, {:ok, %{agent_id: "operator"}}}, ready)

    assert {:live, :redirect, %{to: "/tools/chat/dm/operator"}} = completed.redirected
  end

  defp mount_owner do
    stub(Link, :onboarding, fn
      {:status, @owner} ->
        {:ok,
         %{completed?: false, owner?: true, owner_registered?: true, default_name: "Operator"}}

      {:providers, @owner} ->
        {:ok, [%{id: :openai, name: "OpenAI"}]}
    end)

    {:ok, socket} = Onboarding.mount(%{}, %{}, socket(@owner))
    socket
  end

  defp socket(owner) do
    %Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        current_scope: nil,
        jidoka_user: owner,
        jidoka_prefix: "/tools"
      }
    }
  end

  defp event(socket, event, params) do
    {:noreply, socket} = Onboarding.handle_event(event, params, socket)
    socket
  end

  defp model(provider, id, source, name),
    do: %{provider: provider, id: provider <> ":" <> id, source: source, provider_name: name}

  defp render(socket),
    do: render_component(&Onboarding.render/1, socket.assigns) |> LazyHTML.from_fragment()

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp exists?(document, selector), do: Enum.count(LazyHTML.query(document, selector)) > 0
end
