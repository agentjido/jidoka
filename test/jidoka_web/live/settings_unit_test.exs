defmodule JidokaWeb.SettingsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
  alias JidokaLink.BrowserAuth
  alias JidokaWeb.{HostAuth, SettingsLive}
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @behaviour HostAuth
  @moduletag :unit
  @owner %{id: "owner"}
  @scope %{user: @owner}
  @binding "binding"
  @host_session %{"subject" => "maintainer"}

  @impl HostAuth
  def from_conn(_conn), do: :error
  @impl HostAuth
  def session(_conn), do: %{}
  @impl HostAuth
  def from_session(@host_session), do: {:ok, "host", "maintainer"}

  test "rejects malformed grants and groups multiple targets for an operation" do
    settings = open()
    invalid = %{"label" => "tool", "transport" => "mcp", "grants" => "agents.get"}

    failed = event(settings, "issue-link-credential", %{"link_credential" => invalid})
    assert text(render(failed), "#flash-error") =~ "Check the grants and your sign-in."

    params = %{invalid | "grants" => "agents.get  scout\n  \nagents.get\treader\n"}

    credential = %{
      id: "tool",
      label: "tool",
      transport: "mcp",
      expires_at: ~U[2026-01-31 12:00:00Z],
      revoked_at: nil
    }

    expect(Link, :authentication, 3, fn
      {:host_owner, "host", "maintainer"} ->
        {:ok, @owner, @binding}

      {:issue_link_credential, @scope, input} ->
        assert input == %{params | "grants" => %{"agents.get" => ["reader", "scout"]}}
        {:ok, %{token: "test-token"}}

      {:list_link_credentials, @scope} ->
        {:ok, [credential]}
    end)

    issued = event(settings, "issue-link-credential", %{"link_credential" => params})
    document = render(issued)
    assert text(document, "#issued-link-credential code") == "test-token"

    assert exists?(
             document,
             "#link-credentials button[phx-click=revoke-link-credential][phx-value-id=tool]"
           )

    refute exists?(render(event(issued, "hide-link-credential", %{})), "#issued-link-credential")

    expect(Link, :authentication, 3, fn
      {:host_owner, "host", "maintainer"} ->
        {:ok, @owner, @binding}

      {:revoke_link_credential, @scope, "tool"} ->
        :ok

      {:list_link_credentials, @scope} ->
        {:ok, [%{credential | revoked_at: ~U[2026-01-15 10:00:00Z]}]}
    end)

    revoked = event(issued, "revoke-link-credential", %{"id" => "tool"})
    document = render(revoked)
    assert text(document, "#link-credentials") =~ "Revoked"
    refute exists?(document, "#link-credentials button[phx-click=revoke-link-credential]")
    refute exists?(document, "#issued-link-credential")
  end

  test "refreshes the schedule after a conflict and denies updates if host access is withdrawn" do
    settings = open()

    row = %{
      id: "scout-daily",
      agent_id: "scout",
      agent_name: "Scout",
      definition_version: 3,
      enabled?: true,
      schedule: %{"id" => "daily", "cron" => "0 8 * * *", "prompt" => "Review notes"},
      room_id: "scheduled",
      next_due: nil,
      failure: nil
    }

    params = %{"agent" => "scout", "schedule" => "daily", "version" => "2", "enabled" => "false"}

    expect(Link, :agents, fn {:set_schedule, @owner, "scout", "daily", false, 2} ->
      {:error, :schedule_changed}
    end)

    expect(Link, :agents, fn {:schedules, @owner} -> {:ok, [row]} end)

    conflicted = event(settings, "set-agent-schedule", params)
    document = render(conflicted)
    assert text(document, "#flash-error") =~ "The Agent revision changed."

    assert exists?(
             document,
             "#agent-schedules button[phx-value-version='3'][phx-value-enabled=false]"
           )

    assert exists?(document, "#agent-schedules a[href='/tools/chat/scheduled']")

    expect(Link, :authentication, fn {:host_owner, "host", "maintainer"} ->
      {:error, :withdrawn}
    end)

    blocked = event(settings, "set-agent-schedule", %{params | "version" => "3"})
    assert text(render(blocked), "#flash-error") =~ "Could not update the schedule."
  end

  test "preserves invalid model alias input and handles credential and alias failures" do
    settings = open()
    params = %{"name" => "quick-chat", "model" => "unknown"}

    expect(Link, :inference, fn {:put_alias, "quick-chat", "unknown"} ->
      {:error, :invalid_model}
    end)

    rejected = event(settings, "save-model-alias", %{"model_alias" => params})
    document = render(rejected)
    assert text(document, "#flash-error") =~ "Enter a model ID with its provider."
    assert exists?(document, "#model_alias_name[value=quick-chat]")
    assert exists?(document, "#model_alias_model[value=unknown]")

    expect(Link, :inference, fn {:delete_alias, "quick-chat"} -> {:error, :unavailable} end)
    failed = event(settings, "remove-model-alias", %{"name" => "quick-chat"})
    assert text(render(failed), "#flash-error") =~ "could not remove the model alias"

    expect(Link, :inference, fn {:put_credential, "openai", ""} -> {:error, :empty_api_key} end)
    failed = event(settings, "save-credential", %{"provider" => "openai", "api_key" => ""})
    assert text(render(failed), "#flash-error") =~ "Enter a provider key."

    document = render(settings)
    assert exists?(document, "#provider-openai-form input[type=password]")
    assert exists?(document, "#provider-stored-form button[phx-click=remove-credential]")
    refute exists?(document, "#provider-environment-form")
    assert text(document, "#provider-environment") =~ "Environment override"
  end

  test "renders local scan results and update availability on Settings refresh" do
    settings = open()

    servers = [
      %{id: :ollama, name: "Ollama", endpoint: "http://localhost", ready: true, models: ["one"]},
      %{id: :lmstudio, name: "LM Studio", endpoint: "http://localhost", ready: false, models: []},
      %{id: :vllm, name: "vLLM", endpoint: "http://localhost", ready: false, models: []}
    ]

    {:noreply, scanned} = SettingsLive.handle_async(:scan_local_models, {:ok, servers}, settings)
    document = render(scanned)
    assert text(document, "#local-model-ollama") =~ "1 model available"
    assert text(document, "#local-model-lmstudio") =~ "Start the LM Studio local server"
    assert text(document, "#local-model-vllm") =~ "Start the vLLM local server"
    refute exists?(document, "#rescan-local-models[disabled]")

    for {reason, kind, message} <- [
          {:cooldown, "info", "Wait one minute"},
          {:rate_limited, "info", "GitHub limited checks"},
          {:unavailable, "error", "Could not check for updates"}
        ] do
      expect(Link, :system, fn :check_for_upgrade -> {:error, reason} end)
      assert text(render(event(settings, "check-for-upgrade", %{})), "#flash-" <> kind) =~ message
    end

    update = %{url: "https://example.test/releases/new", version: "2.0.0"}

    expect(Link, :system, fn :upgrade_status ->
      %{upgrade() | status: :available, update: update}
    end)

    assert {:noreply, refreshed} = SettingsLive.handle_info(:upgrade_status_changed, settings)
    document = render(refreshed)
    assert text(document, "#upgrade-check-result") =~ "Jidoka 2.0.0 is available."
    assert exists?(document, "#upgrade-release-link[href='https://example.test/releases/new']")
  end

  test "updates protocol grants without dropping form input and reports a failed revocation" do
    settings = open()
    params = %{"transport" => "a2a", "label" => "Scouting tool", "grants" => "agents.get scout"}
    expect(Link, :authentication, fn {:link_grants, "a2a"} -> ["agents.get", "agents.list"] end)

    protocol = event(settings, "change-link-credential", %{"link_credential" => params})
    document = render(protocol)
    assert exists?(document, "#link-credential-form option[value=a2a][selected]")
    assert exists?(document, "#link-credential-form input[value='Scouting tool']")
    assert text(document, "#link-credential-form textarea") == "agents.get scout"
    assert text(document, "#link-credential-form") =~ "agents.get, agents.list"

    expect(Link, :authentication, 2, fn
      {:host_owner, "host", "maintainer"} -> {:ok, @owner, @binding}
      {:revoke_link_credential, @scope, "gone"} -> {:error, :unavailable}
    end)

    failed = event(protocol, "revoke-link-credential", %{"id" => "gone"})

    assert text(render(failed), "#flash-error [data-part=content]") ==
             "Could not revoke the Link credential."
  end

  test "shows the saved update preference and reports a rejected change" do
    settings = open()

    expect(Link, :system, 2, fn
      {:set_automatic_upgrade_checks, true} -> :ok
      :upgrade_status -> %{upgrade() | automatic?: true, status: :checking}
    end)

    params = %{"upgrades" => %{"automatic" => "true"}}
    enabled = event(settings, "set-automatic-upgrade-checks", params)
    document = render(enabled)
    assert exists?(document, "#upgrade-settings-form input[type=checkbox][checked]")
    assert exists?(document, "#check-for-upgrade[disabled]")
    assert text(document, "#upgrade-check-result") =~ "Checking for updates"

    expect(Link, :system, 2, fn
      {:set_automatic_upgrade_checks, false} -> {:error, :unavailable}
      :upgrade_status -> %{upgrade() | automatic?: true, status: :unavailable}
    end)

    params = %{"upgrades" => %{"automatic" => "false"}}
    failed = event(enabled, "set-automatic-upgrade-checks", params)
    document = render(failed)
    assert text(document, "#flash-error [data-part=content]") == "Could not save update settings."
    assert exists?(document, "#upgrade-settings-form input[type=checkbox][checked]")
    assert text(document, "#upgrade-check-result") =~ "Update information is unavailable"

    expect(Link, :system, 2, fn
      :check_for_upgrade -> :ok
      :upgrade_status -> %{upgrade() | status: :pending}
    end)

    checked = event(enabled, "check-for-upgrade", %{})
    assert text(render(checked), "#upgrade-check-result") =~ "24-hour waiting period"

    expect(Link, :system, fn :upgrade_status -> %{upgrade() | status: :current} end)
    assert {:noreply, current} = SettingsLive.handle_info(:upgrade_status_changed, enabled)
    assert text(render(current), "#upgrade-check-result") =~ "Jidoka is up to date."
  end

  test "refreshes provider cards after saving and removing a key without displaying its value" do
    settings = open()
    params = %{"provider" => "openai", "api_key" => "test-key"}

    expect(Link, :inference, fn {:put_credential, "openai", "test-key"} ->
      {:error, :unavailable}
    end)

    failed = event(settings, "save-credential", params)

    assert text(render(failed), "#flash-error [data-part=content]") ==
             "Jidoka could not save the provider key."

    expect(Link, :inference, 2, fn
      {:put_credential, "openai", "test-key"} -> :ok
      :providers -> [%{id: "openai", name: "OpenAI", source: :stored, env_var: nil}]
    end)

    stored = event(settings, "save-credential", params)
    document = render(stored)
    assert text(document, "#flash-info [data-part=content]") == "Provider key saved."

    assert exists?(
             document,
             "#configured-providers #provider-openai-form button[phx-click=remove-credential]"
           )

    refute exists?(document, "#provider-openai-form input[value='test-key']")

    expect(Link, :inference, fn {:delete_credential, "openai"} -> {:error, :unavailable} end)
    failed = event(stored, "remove-credential", %{"provider" => "openai"})

    assert text(render(failed), "#flash-error [data-part=content]") ==
             "Jidoka could not remove the provider key."

    expect(Link, :inference, 2, fn
      {:delete_credential, "openai"} -> :ok
      :providers -> [%{id: "openai", name: "OpenAI", source: :missing, env_var: nil}]
    end)

    removed = event(stored, "remove-credential", %{"provider" => "openai"})
    document = render(removed)
    assert text(document, "#flash-info [data-part=content]") == "Provider key removed."
    assert exists?(document, "#available-providers #provider-openai-form")
    refute exists?(document, "#provider-openai-form button[phx-click=remove-credential]")
  end

  test "refreshes a saved alias and distinguishes list errors from an empty list" do
    settings = open()
    params = %{"model_alias" => %{"name" => "quick-chat", "model" => "local:chat"}}

    for {reason, message} <- [
          {:invalid_model_role, "Enter a name such as quick-chat."},
          {:unavailable, "Jidoka could not save the model alias."}
        ] do
      expect(Link, :inference, fn {:put_alias, "quick-chat", "local:chat"} -> {:error, reason} end)

      failed = event(settings, "save-model-alias", params)
      assert text(render(failed), "#flash-error [data-part=content]") == message
      assert exists?(render(failed), "#model_alias_name[value=quick-chat]")
    end

    expect(Link, :inference, 2, fn
      {:put_alias, "quick-chat", "local:chat"} -> :ok
      :aliases -> {:ok, %{"quick-chat" => "local:chat"}}
    end)

    saved = event(settings, "save-model-alias", params)
    document = render(saved)
    assert text(document, "#flash-info [data-part=content]") == "Model alias saved."
    assert text(document, "#model-alias-list article") =~ "local:chat"
    refute exists?(document, "#model_alias_name[value=quick-chat]")

    expect(Link, :inference, 2, fn
      {:delete_alias, "quick-chat"} -> :ok
      :aliases -> {:error, :unavailable}
    end)

    removed = event(saved, "remove-model-alias", %{"name" => "quick-chat"})
    document = render(removed)
    assert text(document, "#flash-info [data-part=content]") == "Model alias removed."
    assert text(document, "#model-aliases") =~ "Jidoka could not load the aliases."
    refute exists?(document, "#no-model-aliases")
  end

  test "preserves dictation configuration on rejection and renders the saved model on success" do
    settings = open()
    params = %{"dictation" => %{"model" => "openai:transcribe"}}

    expect(Link, :inference, fn {:configure_dictation, "openai:transcribe"} ->
      {:error, :not_available}
    end)

    failed = event(settings, "save-dictation-model", params)

    assert text(render(failed), "#flash-error [data-part=content]") ==
             "Select an available transcription model."

    assert exists?(render(failed), "#dictation-settings-form option[value=''][selected]")

    expect(Link, :inference, 3, fn
      {:configure_dictation, "openai:transcribe"} -> :ok
      :dictation_model -> %{provider: "OpenAI", model: "openai:transcribe"}
      :dictation_options -> [{"Transcribe", "openai:transcribe"}]
    end)

    document = render(event(settings, "save-dictation-model", params))

    assert exists?(
             document,
             "#dictation-settings-form option[value='openai:transcribe'][selected]"
           )

    assert text(document, "#dictation") =~ "Jidoka sends recordings to OpenAI."
  end

  test "offers provider linking only on the standalone Settings page" do
    expect(BrowserAuth, :providers, fn -> ["github", "google"] end)
    standalone = open(:standalone) |> render()

    assert exists?(
             standalone,
             "#link-sign-in-github[method=post][action='/auth/providers/github/link']"
           )

    assert exists?(
             standalone,
             "#link-sign-in-google[method=post][action='/auth/providers/google/link']"
           )

    assert text(standalone, "#link-sign-in-github button") == "Link GitHub"
    assert text(standalone, "#link-sign-in-google button") == "Link Google"
    refute exists?(render(open()), "#sign-in-providers")
  end

  test "account forms clear credentials and report write errors" do
    socket = open()
    attrs = %{"name" => "Research", "model" => "openai:gpt-5-mini", "api_key" => "fixture-key"}
    account = %{id: "owner:12345678", name: "Research", model: "openai:gpt-5-mini"}

    stub(Link, :inference, fn
      {:create_connection, @owner, ^attrs} -> {:ok, account}
      {:create_connection, @owner, _} -> {:error, :invalid_inference_connection}
      {:connections, @owner} -> {:ok, [account]}
      {:rotate_connection, @owner, "a", "key"} -> {:ok, account}
      {:rotate_connection, @owner, _, _} -> {:error, :unavailable}
      {:revoke_connection, @owner, "a"} -> :ok
      {:revoke_connection, @owner, _} -> {:error, :unavailable}
    end)

    invalid = event(socket, "create-connection", %{"connection" => Map.delete(attrs, "model")})
    assert invalid.assigns.connection_form.params == %{"name" => "Research"}
    saved = event(socket, "create-connection", %{"connection" => attrs})
    assert saved.assigns.connection_form.params == %{}
    assert exists?(render(saved), "#account-12345678-rotate")

    for id <- ["a", "gone"] do
      level = if id == "a", do: :info, else: :error

      rotated =
        event(socket, "rotate-connection", %{"replacement" => %{"id" => id, "api_key" => "key"}})

      revoked = event(socket, "revoke-connection", %{"id" => id})
      assert Phoenix.Flash.get(rotated.assigns.flash, level)
      assert Phoenix.Flash.get(revoked.assigns.flash, level)
    end
  end

  defp open(target \\ :embedded) do
    stub(Link, :inference, fn
      {:connections, @owner} ->
        {:ok, []}

      {:scan, [mode: :local, refresh?: false]} ->
        %{local_servers: []}

      :aliases ->
        {:ok, %{}}

      :providers ->
        [
          %{id: "openai", name: "OpenAI", source: :missing, env_var: nil},
          %{id: "stored", name: "Stored", source: :stored, env_var: nil},
          %{id: "environment", name: "Environment", source: :environment, env_var: "APP_KEY"}
        ]

      :dictation_model ->
        nil

      :dictation_options ->
        []
    end)

    stub(Link, :authentication, fn
      {:host_owner, "host", "maintainer"} -> {:ok, @owner, @binding}
      {:link_grants, "mcp"} -> ["agents.get"]
      {:list_link_credentials, @scope} -> {:ok, []}
      :sign_out_path -> "/sign-out"
    end)

    stub(Link, :agents, fn {:schedules, @owner} -> {:ok, []} end)
    stub(Link, :system, fn :upgrade_status -> upgrade() end)

    socket = %Socket{
      assigns: %{
        __changed__: %{},
        flash: %{},
        current_scope: @scope,
        jidoka_prefix: if(target == :embedded, do: "/tools", else: ""),
        jidoka_binding_id: if(target == :embedded, do: @binding),
        jidoka_host_adapter: __MODULE__,
        jidoka_host_session: @host_session
      },
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }

    {:ok, socket} = SettingsLive.mount(%{}, %{}, socket)
    socket
  end

  defp upgrade do
    %{
      configured?: true,
      automatic?: false,
      status: :disabled,
      installed: "1.0.0",
      last_checked_at: nil,
      update: nil
    }
  end

  defp event(socket, event, params) do
    {:noreply, socket} = SettingsLive.handle_event(event, params, socket)
    socket
  end

  defp render(socket),
    do: render_component(&SettingsLive.render/1, socket.assigns) |> LazyHTML.from_fragment()

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp exists?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))
end
