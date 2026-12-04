Code.require_file("link_helper.exs", __DIR__)

defmodule JidokaLinkTest.LocalOperationsTest do
  use ExUnit.Case, async: false

  import JidokaLinkTest.Helpers
  import Mimic, only: [verify_on_exit!: 1]

  alias JidokaLink.BrowserAuth

  @moduletag :unit
  @model "openai:gpt-5-mini"
  @agent "desk"

  setup :verify_on_exit!

  setup do
    Mimic.copy(Jidoka)
    :ok
  end

  test "onboarding passes the owner and the configured scan and verification options" do
    owner = struct(BrowserAuth.user_resource(), id: "owner", node_owner: true)
    scan_opts = [refresh?: true]
    verify_opts = [mode: :local]
    put_test_env(:jidoka, :onboarding_scan_options, scan_opts)
    put_test_env(:jidoka, :onboarding_verify_options, verify_opts)

    Mimic.expect(Jidoka, :onboarding_status, fn ^owner ->
      {:ok, %{completed?: false, default_name: "Jido"}}
    end)

    Mimic.expect(Jidoka, :onboarding_access, fn :standalone, ^owner -> {:ok, :pending} end)
    Mimic.expect(Jidoka, :onboarding_providers, fn ^owner -> [%{id: :openai}] end)

    Mimic.expect(Jidoka, :scan_onboarding_models, fn ^owner, ^scan_opts -> %{models: [@model]} end)

    Mimic.expect(Jidoka, :put_onboarding_credential, fn ^owner, :openai, "fixture-key" -> :ok end)
    Mimic.expect(Jidoka, :put_onboarding_name, fn ^owner, "Desk" -> {:ok, "Desk"} end)

    Mimic.expect(Jidoka, :finish_onboarding, fn ^owner, "Desk", @model, ^verify_opts ->
      {:ok, %{agent_id: @agent}}
    end)

    assert {:ok, %{completed?: false, default_name: "Jido"}} =
             JidokaLink.onboarding({:status, owner})

    assert {:ok, :pending} = JidokaLink.onboarding({:access, :standalone, owner})
    assert [%{id: :openai}] = JidokaLink.onboarding({:providers, owner})
    assert %{models: [@model]} = JidokaLink.onboarding({:scan, owner})
    assert :ok = JidokaLink.onboarding({:put_credential, owner, :openai, "fixture-key"})
    assert {:ok, "Desk"} = JidokaLink.onboarding({:put_name, owner, "Desk"})
    assert {:ok, %{agent_id: @agent}} = JidokaLink.onboarding({:finish, owner, "Desk", @model})
  end

  test "keeps inference settings and transcription results in their local Elixir form" do
    provider = %{id: :openai, state: :configured}
    alias_record = %{name: "desk", model: @model}
    scan_opts = [mode: :local, refresh?: false]
    audio = <<1, 5, 9>>

    Mimic.expect(Jidoka, :inference_provider_statuses, fn -> [provider] end)
    Mimic.expect(Jidoka, :import_inference_environment_credentials, fn -> {:ok, [:openai]} end)
    Mimic.expect(Jidoka, :put_inference_provider_credential, fn :openai, "fixture-key" -> :ok end)
    Mimic.expect(Jidoka, :delete_inference_provider_credential, fn :openai -> :ok end)
    Mimic.expect(Jidoka, :inference_model_aliases, fn -> [alias_record] end)
    Mimic.expect(Jidoka, :put_inference_model_alias, fn "desk", @model -> {:ok, alias_record} end)
    Mimic.expect(Jidoka, :delete_inference_model_alias, fn "desk" -> :ok end)
    Mimic.expect(Jidoka, :scan_inference, fn ^scan_opts -> %{local_servers: []} end)
    Mimic.expect(Jidoka, :dictation_options, fn -> [%{id: @model, provider: :openai}] end)
    Mimic.expect(Jidoka, :configure_dictation, fn @model -> {:ok, @model} end)
    Mimic.expect(Jidoka, :dictation_model, fn -> @model end)

    Mimic.expect(Jidoka, :transcribe_dictation, fn @model, ^audio, 35 ->
      {:ok, "Transcribed text"}
    end)

    assert [^provider] = JidokaLink.inference(:providers)
    assert {:ok, [:openai]} = JidokaLink.inference(:import_credentials)
    assert :ok = JidokaLink.inference({:put_credential, :openai, "fixture-key"})
    assert :ok = JidokaLink.inference({:delete_credential, :openai})
    assert [^alias_record] = JidokaLink.inference(:aliases)
    assert {:ok, ^alias_record} = JidokaLink.inference({:put_alias, "desk", @model})
    assert :ok = JidokaLink.inference({:delete_alias, "desk"})
    assert %{local_servers: []} = JidokaLink.inference({:scan, scan_opts})
    assert [%{id: @model, provider: :openai}] = JidokaLink.inference(:dictation_options)
    assert {:ok, @model} = JidokaLink.inference({:configure_dictation, @model})
    assert @model = JidokaLink.inference(:dictation_model)
    assert is_map(JidokaLink.inference(:dictation_limits))

    assert {:ok, "Transcribed text"} =
             JidokaLink.inference({:transcribe_dictation, @model, audio, 35})
  end

  test "returns current upgrade state and uses the caller for notifications" do
    observer = self()
    Mimic.expect(Jidoka, :subscribe_to_upgrades, fn -> if self() == observer, do: :ok end)
    Mimic.expect(Jidoka, :set_automatic_upgrade_checks, fn false -> :ok end)
    Mimic.expect(Jidoka, :upgrade_status, fn -> %{status: :idle, automatic?: false} end)
    Mimic.expect(Jidoka, :check_for_upgrade, fn -> {:error, :offline} end)
    Mimic.expect(Jidoka, :system_health, fn -> %{status: :healthy, agent_count: 3} end)

    assert :ok = JidokaLink.system(:subscribe_to_upgrades)
    assert :ok = JidokaLink.system({:set_automatic_upgrade_checks, false})
    assert %{status: :idle, automatic?: false} = JidokaLink.system(:upgrade_status)
    assert {:error, :offline} = JidokaLink.system(:check_for_upgrade)
    assert %{status: :healthy, agent_count: 3} = JidokaLink.system_health()
  end

  test "passes expected versions when editing, approving, or restoring a saved definition" do
    owner = struct(BrowserAuth.user_resource(), id: "owner", node_owner: true)
    room = "room_operator"
    revision = %{id: @agent, stream_version: 5}
    draft = %{id: "draft", stream_version: 3, document: %{"id" => @agent}}
    fields = %{"name" => "Research"}
    document = %{"id" => @agent}

    Mimic.expect(Jidoka, :create_agent, fn ^document -> {:ok, %{revision | stream_version: 1}} end)

    Mimic.expect(Jidoka, :list_agent_definitions, fn -> {:ok, [revision]} end)
    Mimic.expect(Jidoka, :agent_definition_history, fn @agent -> {:ok, [revision]} end)
    Mimic.expect(Jidoka, :list_agent_drafts, fn ^owner, ^room -> {:ok, [draft]} end)

    Mimic.expect(Jidoka, :edit_agent_draft, fn ^owner, ^room, "draft", 2, ^fields ->
      {:ok, draft}
    end)

    Mimic.expect(Jidoka, :approve_agent_draft, fn ^owner, ^room, "draft", 3 -> {:ok, revision} end)

    Mimic.expect(Jidoka, :revise_agent_fields, fn ^owner, @agent, 5, ^fields ->
      {:error, {:agent_stream_conflict, 6}}
    end)

    Mimic.expect(Jidoka, :restore_agent, fn @agent, 3, [expected_stream_version: 6] ->
      {:ok, %{revision | stream_version: 7}}
    end)

    assert "operator" == JidokaLink.agents(:operator_id)
    assert {:ok, %{stream_version: 1}} = JidokaLink.agents({:create_document, document})
    assert {:ok, [^revision]} = JidokaLink.agents(:list)
    assert {:ok, [^revision]} = JidokaLink.agents({:history, @agent})
    assert {:ok, [^draft]} = JidokaLink.agents({:list_drafts, owner, room})
    assert {:ok, ^draft} = JidokaLink.agents({:edit_draft, owner, room, "draft", 2, fields})
    assert {:ok, ^revision} = JidokaLink.agents({:approve_draft, owner, room, "draft", 3})

    assert {:error, {:agent_stream_conflict, 6}} =
             JidokaLink.agents({:revise_fields, owner, @agent, 5, fields})

    assert {:ok, %{stream_version: 7}} = JidokaLink.agents({:restore, @agent, 3, 6})
  end
end
