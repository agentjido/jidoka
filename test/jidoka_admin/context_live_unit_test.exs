defmodule JidokaAdmin.ContextLiveUnitTest do
  use ExUnit.Case, async: true

  import Mimic
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Jidoka.{Agents, Chat, Inference, Runtime, Settings, Storage}
  alias JidokaAdmin.ContextLive
  alias Phoenix.LiveView.{Lifecycle, Socket}

  @endpoint JidokaWeb.Endpoint
  @moduletag :unit

  setup :verify_on_exit!

  test "renders an inference check in place through pending, failed and complete states" do
    expect(Inference, :provider_statuses, fn -> [] end)
    expect(Inference, :list_model_aliases, fn -> {:ok, %{}} end)
    expect(Inference, :list_usage, fn 25 -> {:ok, []} end)
    expect(Inference, :usage_trends, fn _, _ -> {:ok, []} end)
    expect(Agents, :operator_version, fn -> {:error, :agent_not_found} end)
    expect(Inference, :dictation_model, fn -> nil end)
    expect(Settings, :get, fn "dictation.model" -> {:error, :setting_not_found} end)

    {:noreply, socket} = ContextLive.handle_params(%{}, "/admin/inference", socket(:inference))
    assert text(socket, "#admin-context-scan-pending") =~ "Checking current status"

    {:noreply, socket} =
      ContextLive.handle_async({:check, :inference}, {:exit, :shutdown}, socket)

    assert text(socket, "#admin-context-scan-unavailable") == "This data is unavailable."

    assessment = %{
      findings: [%{kind: :harness, id: :fixture, name: "Fixture harness", status: :ready}],
      models: [],
      local_servers: []
    }

    {:noreply, socket} =
      ContextLive.handle_async({:check, :inference}, {:ok, {:ok, {assessment, %{}}}}, socket)

    assert text(socket, "#admin-context-scan-rows tr") =~ ~r/Fixture harness\s*Harness\s*Ready/
    assert text(socket, "#admin-context-local_models-empty") == "No local server reported models."

    assert text(socket, "#admin-page-sections a[href='#admin-context-local_models']") ==
             "Discovered local models"

    assert text(socket, "#admin-context-inference_config-rows") =~ "Saved Operator model"
  end

  test "renders disabled object storage and links to Turns with missing references" do
    expect(Storage, :object_storage_enabled?, fn -> false end)
    reject(&Storage.health/0)

    expect(Storage, :object_storage_configuration, fn ->
      %{enabled?: false, region: nil, encryption: nil}
    end)

    expect(Storage, :checkpoint_adapter, fn -> {Jidoka.Storage.Checkpoints, []} end)
    expect(Storage, :repo, fn -> Jidoka.Repo end)
    expect(Storage, :data_layer, fn -> AshSqlite.DataLayer end)
    expect(Storage, :target, fn -> :desktop end)
    expect(Storage, :migration_status, fn -> {:ok, [{:up, 12, "add_rooms"}]} end)
    expect(Storage, :checkpoint_usage, fn -> {:error, :unavailable} end)
    expect(Agents, :definition_counts, fn -> {:error, :unavailable} end)
    expect(Chat, :inspect_reply_work, fn :recent -> {:ok, []} end)

    expect(Chat, :reply_missing_references, fn ->
      {:ok,
       [
         %{
           id: "turn",
           room_id: "room",
           agent_id: "agent",
           room_missing?: false,
           trigger_missing?: true
         }
       ]}
    end)

    {:noreply, socket} = ContextLive.handle_params(%{}, "/admin/storage", socket(:storage))
    assert text(socket, "#admin-context-object_storage_status-rows") =~ "Disabled"

    assert text(socket, "#admin-context-checkpoint_usage-unavailable") ==
             "This data is unavailable."

    assert text(socket, "#admin-context-missing_references a[href='/admin/traces?turn=turn']") ==
             "turn"
  end

  test "changes the compared revisions without dropping the selected Agent" do
    expect(Agents, :list, fn ->
      {:ok,
       [
         %{
           id: "operator",
           document: %{"name" => "Operator"},
           definition_version: 2,
           created_at: nil
         }
       ]}
    end)

    expect(Agents, :capabilities, fn -> [] end)
    expect(Runtime, :agent_status, fn "operator" -> {:error, :unavailable} end)

    expect(Agents, :history, 2, fn "operator" ->
      {:ok,
       [%{definition_version: 1, created_at: nil}, %{definition_version: 2, created_at: nil}]}
    end)

    expect(Agents, :inspection_revision, 2, fn "operator", version ->
      {:ok,
       %{
         name: "Operator",
         model: %{"model" => "fixture:#{version}"},
         capabilities: [],
         plugins: [],
         realm_plugins: []
       }}
    end)

    {:noreply, socket} =
      ContextLive.handle_params(%{"agent" => "operator"}, "/admin/agents", socket(:agents))

    assert text(socket, "#admin-context-definitions a[href='/admin/agents?agent=operator']") ==
             "operator"

    assert text(socket, "#admin-compare-revisions select[name='compare[from]'] option[selected]") ==
             "1"

    assert text(socket, "#admin-compare-revisions select[name='compare[to]'] option[selected]") ==
             "2"

    {:noreply, patched} =
      ContextLive.handle_event("compare", %{"compare" => %{"from" => "2", "to" => "1"}}, socket)

    assert {:live, :patch, %{to: "/admin/agents?agent=operator&from=2&to=1"}} = patched.redirected
  end

  test "preserves instance filters and selects the correct wait and Session" do
    stub(Runtime, :configuration_status, fn ->
      %{namespace: "test", persistence: nil, runtime_running?: true, reply_worker_running?: false}
    end)

    stub(Runtime, :resident_agents, fn -> {:ok, []} end)

    instance = %{
      agent_id: "instance:queue:12",
      definition_id: "review",
      definition_version: 1,
      work_state: :waiting,
      residency: :passivated,
      turn_id: "pending",
      waits: [%{path: ["draft", "approval"], id: "wait-id"}],
      session_id: "headless_saved",
      last_outcome: "completed",
      next_wake: 1_000
    }

    expect(Runtime, :get_agent_instance, fn "instance:queue:12" -> {:ok, instance} end)

    expect(Runtime, :list_agent_instances, fn opts ->
      assert opts[:definition_id] == "review"
      assert opts[:definition_version] == 1
      assert opts[:work_state] == :waiting
      assert opts[:after] == "instance:queue:11"
      {:ok, %{instances: [instance], next: instance.agent_id}}
    end)

    fields = %{
      "definition" => "review",
      "revision" => "1",
      "state" => "waiting",
      "instance" => instance.agent_id,
      "after" => "instance:queue:11"
    }

    {:noreply, socket} = ContextLive.handle_params(fields, "/admin/runtime", socket(:runtime))
    assert text(socket, "#admin-context-instances-rows") =~ "draft / approval"
    assert text(socket, "#admin-context-instance-rows") =~ "wait-id"

    assert text(
             socket,
             "#admin-context-instance-rows a[href='/admin/traces?session=headless_saved']"
           ) == "View trace"

    assert text(socket, "#admin-context-instances a[href*='after=instance%3Aqueue%3A12']") ==
             "Next page"

    {:noreply, patch} = ContextLive.handle_event("filter-instances", %{"fleet" => fields}, socket)

    assert {:live, :patch, %{to: "/admin/runtime?definition=review&revision=1&state=waiting"}} =
             patch.redirected

    expect(Runtime, :list_agent_instances, fn opts ->
      assert opts[:definition_version] == :invalid
      assert opts[:work_state] == :invalid
      {:error, :invalid_instance_page}
    end)

    {:noreply, invalid} =
      ContextLive.handle_params(
        %{"revision" => "bad", "state" => "other"},
        "/admin/runtime",
        socket(:runtime)
      )

    assert text(invalid, "#admin-context-instances-unavailable") =~ "unavailable"
  end

  defp socket(action) do
    %Socket{
      assigns: %{__changed__: %{}, live_action: action, flash: %{}},
      private: %{lifecycle: %Lifecycle{}, live_temp: %{}}
    }
  end

  defp text(socket, selector) do
    render_component(&ContextLive.render/1, socket.assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.text()
    |> String.trim()
  end
end
