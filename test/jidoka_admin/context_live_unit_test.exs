Code.require_file("unit_mocks_test.exs", __DIR__)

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
