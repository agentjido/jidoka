defmodule JidokaWeb.OnboardingUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
  alias JidokaLink.BrowserAuth
  alias JidokaWeb.OnboardingLive, as: Onboarding
  alias Phoenix.LiveView.Socket

  @moduletag :unit
  @owner %{id: "owner"}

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

    assert text(document, "#onboarding-steps li[aria-current=step]") =~ "Owner"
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

  test "chooses an owner entry form for the current authentication mode" do
    expect(Link, :onboarding, 4, fn {:status, nil} ->
      {:ok,
       %{completed?: false, owner?: false, owner_registered?: true, default_name: "Operator"}}
    end)

    stub(Link, :authentication, fn
      {:password_form, :sign_in} -> %{path: "/auth/user/password/sign_in", confirmation?: false}
      :sign_in_path -> "/sign-in"
    end)

    expect(Link, :authentication, fn :local_device? -> true end)
    assert {:ok, local} = Onboarding.mount(%{}, %{}, socket(nil))
    assert exists?(render(local), "#owner-local-device-form")

    expect(Link, :authentication, fn :local_device? -> false end)
    assert {:ok, password} = Onboarding.mount(%{}, %{}, socket(nil))

    assert exists?(
             render(password),
             "#owner-password-form[action='/tools/auth/user/password/sign_in']"
           )

    standalone = Phoenix.Component.assign(socket(nil), :jidoka_prefix, "")
    expect(BrowserAuth, :magic_link_enabled?, fn -> true end)
    expect(Link, :authentication, fn :local_device? -> false end)

    assert {:ok, magic} =
             Onboarding.mount(
               %{},
               %{"jidoka_local_sign_in_email" => "owner@example.test"},
               standalone
             )

    assert exists?(render(magic), "#owner-magic-link-form input[value='owner@example.test']")
    assert exists?(render(magic), "#owner-local-mail")

    expect(BrowserAuth, :magic_link_enabled?, fn -> false end)
    expect(Link, :authentication, fn :local_device? -> false end)
    assert {:ok, password} = Onboarding.mount(%{}, %{}, standalone)
    refute exists?(render(password), "#owner-magic-link-form")
    assert exists?(render(password), "#owner-other-sign-in[href='/sign-in']")
  end

  test "offers password registration when a host permits it and has no owner" do
    expect(Link, :onboarding, fn {:status, nil} ->
      {:ok,
       %{completed?: false, owner?: false, owner_registered?: false, default_name: "Operator"}}
    end)

    expect(Link, :authentication, 4, fn
      :local_device? ->
        false

      :password_registration? ->
        true

      {:password_form, :register} ->
        %{path: "/auth/user/password/register", confirmation?: true}

      :sign_in_path ->
        "/sign-in"
    end)

    assert {:ok, setup} = Onboarding.mount(%{}, %{}, socket(nil))
    document = render(setup)
    assert exists?(document, "#owner-password-form[action='/tools/auth/user/password/register']")
    assert exists?(document, "#owner-password-form input[name='user[password_confirmation]']")
  end

  test "reports unavailable setup and redirects an owner who already completed it" do
    expect(Link, :onboarding, fn {:status, @owner} -> {:error, :unavailable} end)
    assert {:ok, unavailable} = Onboarding.mount(%{}, %{}, socket(@owner))

    assert {:noreply, ^unavailable} =
             Onboarding.handle_params(%{"step" => "inference"}, "/", unavailable)

    assert exists?(render(unavailable), "#onboarding-unavailable[role=alert]")

    expect(Link, :onboarding, 2, fn {:status, @owner} ->
      {:ok, %{completed?: true, agent_id: "operator"}}
    end)

    assert {:ok, completed} = Onboarding.mount(%{}, %{}, socket(@owner))
    assert {:redirect, %{to: "/tools/chat/dm/operator"}} = completed.redirected
  end

  test "keeps failed name changes on the name form and allows correction" do
    owner_step = mount_owner()
    {:noreply, name_step} = Onboarding.handle_params(%{}, "/", owner_step)
    params = %{"operator" => %{"name" => "My Operator"}}
    changed = event(name_step, "change-name", params)
    assert exists?(render(changed), "#operator-name[value='My Operator']")

    for {reason, message} <- [
          {:invalid_agent_name, "Enter an Agent name of 200 bytes or less."},
          {:owner_required, "Sign in as the owner to continue."},
          {:unavailable, "Jidoka could not save this name."}
        ] do
      expect(Link, :onboarding, fn {:put_name, @owner, "My Operator"} -> {:error, reason} end)

      failed = event(changed, "save-name", params)
      assert text(render(failed), "#flash-error") =~ message
      assert exists?(render(failed), "#operator-name[value='My Operator']")
    end
  end

  test "rescans after storing a provider key and blocks duplicate completion requests" do
    socket = mount_owner()
    {:noreply, inference} = Onboarding.handle_params(%{"step" => "inference"}, "/", socket)
    scanning = event(inference, "scan", %{})
    assert exists?(render(scanning), "#scan-models[disabled]")

    {:noreply, empty} =
      Onboarding.handle_async(
        :scan,
        {:ok, {:ok, %{models: [], recommended_model: nil}}},
        scanning
      )

    assert exists?(render(empty), "#operator-no-models")

    form = event(empty, "add-credential", %{})
    params = %{"credential" => %{"provider" => "openai", "api_key" => "test-key"}}

    for {reason, message} <- [
          {:owner_required, "Sign in as the owner"},
          {:unavailable, "Jidoka could not save this provider key"}
        ] do
      expect(Link, :onboarding, fn {:put_credential, @owner, "openai", "test-key"} ->
        {:error, reason}
      end)

      failed = event(form, "save-credential", params)
      assert text(render(failed), "#flash-error") =~ message
      refute exists?(render(failed), "#operator-provider-form input[value='test-key']")
    end

    expect(Link, :onboarding, fn {:put_credential, @owner, "openai", "test-key"} -> :ok end)
    rescanning = event(form, "save-credential", params)
    assert exists?(render(rescanning), "#scan-models[disabled]")
    refute exists?(render(rescanning), "#operator-provider-form")

    model = model("local", "one", :local, "Local")

    {:noreply, ready} =
      Onboarding.handle_async(
        :scan,
        {:ok, {:ok, %{models: [model], recommended_model: nil}}},
        rescanning
      )

    no_source = event(ready, "change-inference", %{"operator" => %{"source" => "removed"}})
    refute exists?(render(no_source), "#operator-model option[value='local:one'][selected]")

    finish = %{"operator" => %{"model" => model.id}}
    checking = event(ready, "finish", finish)
    assert exists?(render(checking), "#operator-verify-pending")
    assert exists?(render(checking), "#finish-operator-setup[disabled]")
    assert ^checking = event(checking, "finish", finish)
    assert ^checking = event(checking, "save-credential", params)

    for {reason, message} <- [
          {:invalid_agent_name, "Enter an Agent name"},
          {:operator_conflict, "An Agent already uses the Operator ID"},
          {:rate_limited, "The provider limited this request"},
          {:invalid_model, "Select a model from the list"},
          {:owner_required, "Sign in as the owner"},
          {:unavailable_backend, "Jidoka could not finish setup"}
        ] do
      {:noreply, failed} = Onboarding.handle_async(:finish, {:ok, {:error, reason}}, checking)
      assert text(render(failed), "#flash-error") =~ message
      refute exists?(render(failed), "#finish-operator-setup[disabled]")
    end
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

  defp exists?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))
end
