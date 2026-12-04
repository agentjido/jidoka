defmodule JidokaWeb.SettingsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias JidokaLink, as: Link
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

  setup_all do
    :ok = Mimic.copy(Link)
  end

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

  defp open do
    stub(Link, :inference, fn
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
        jidoka_prefix: "/tools",
        jidoka_binding_id: @binding,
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

  defp exists?(document, selector), do: Enum.count(LazyHTML.query(document, selector)) > 0
end
