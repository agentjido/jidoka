defmodule JidokaAdmin.ContextsTest do
  use ExUnit.Case, async: true

  import Mimic

  alias Jidoka.{Accounts, Agents, Chat, Inference, Realm, Runtime, Settings, Storage, System}
  alias JidokaAdmin.Contexts

  @moduletag :unit
  @stored_at ~U[2026-12-01 12:00:00Z]
  @stored_ms DateTime.to_unix(@stored_at, :millisecond)
  @model "openai:gpt-4o-mini"

  setup :verify_on_exit!

  test "shows account and access status without returning owner email" do
    stub(Accounts, :sign_in_configuration, fn ->
      %{
        profile: :standalone,
        owner_configured?: true,
        local_device?: false,
        password_registration?: true,
        email_delivery?: false,
        oauth_providers: [:github, :google]
      }
    end)

    expect(Accounts, :owner, fn ->
      {:ok, %{id: "owner", inserted_at: @stored_at, email: "private@example.test"}}
    end)

    expect(Accounts, :owner_access_counts, fn "owner" ->
      {:ok, %{host_bindings: 2, link_credentials: 1, token: "private-token"}}
    end)

    panels = Contexts.load(:accounts, %{})

    assert panel(panels, :owner).rows == [
             ["Status", "Claimed"],
             ["Account ID", "owner"],
             ["Created", "2026-12-01 12:00:00 UTC"]
           ]

    assert panel(panels, :owner_access).rows == [
             ["Active host bindings", 2],
             ["Active Link credentials", 1]
           ]

    assert ["OAuth providers", "Github, Google"] in panel(panels, :sign_in).rows

    expect(Accounts, :owner, fn -> {:ok, nil} end)

    assert [_, %{rows: [["Status", "Unclaimed"]]}, %{state: :empty}] =
             Contexts.load(:accounts, %{})

    expect(Accounts, :owner, fn -> {:error, :unavailable} end)
    assert [_, %{state: :unavailable}, %{state: :unavailable}] = Contexts.load(:accounts, %{})

    expect(Accounts, :owner, fn -> {:ok, %{id: "owner", inserted_at: @stored_at}} end)
    expect(Accounts, :owner_access_counts, fn "owner" -> {:error, :unavailable} end)
    assert [_, %{state: :ready}, %{state: :unavailable}] = Contexts.load(:accounts, %{})
  end

  test "lists Agent definitions and compares saved revisions with valid defaults" do
    stub(Agents, :list, fn ->
      {:ok,
       [
         %{
           id: "operator",
           document: %{"name" => "Operator"},
           definition_version: 2,
           created_at: @stored_at
         }
       ]}
    end)

    stub(Agents, :capabilities, fn ->
      [
        %{"kind" => "action", "readiness" => %{"available" => true}},
        %{"kind" => "action", "readiness" => %{"available" => true}},
        %{"kind" => "tool", "readiness" => %{"available" => false}}
      ]
    end)

    assert [
             %{rows: [["Operator", {:patch, "/admin/agents?agent=operator", "operator"}, 2, _]]},
             %{rows: [["action", "Yes", 2], ["tool", "No", 1]]}
           ] = Contexts.load(:agents, %{"agent" => String.duplicate("x", 65)})

    stub(Runtime, :agent_status, fn "operator" ->
      {:ok, %{saved_definition_version: 2, definition_version: 1, residency: :active}}
    end)

    stub(Agents, :history, fn "operator" ->
      {:ok,
       [
         %{definition_version: 1, created_at: @stored_at},
         %{definition_version: 2, created_at: @stored_at}
       ]}
    end)

    stub(Agents, :inspection_revision, fn
      "operator", 1 -> {:ok, revision(@model)}
      "operator", 2 -> {:ok, revision("openai:gpt-5-mini")}
    end)

    panels = Contexts.load(:agents, %{"agent" => "operator", "from" => "invalid", "to" => "99"})

    assert panel(panels, :revision_comparison).comparison.params == %{
             "agent" => "operator",
             "from" => 1,
             "to" => 2
           }

    assert ["Model", @model, "openai:gpt-5-mini", "Changed"] in panel(
             panels,
             :revision_comparison
           ).rows

    assert ["Declared plugins", "None", "None", "Same"] in panel(panels, :revision_comparison).rows

    assert [
             "Revision update",
             "Saved revision differs from the running revision. Activate it to apply it."
           ] in panel(panels, :agent_runtime).rows

    reversed = Contexts.load(:agents, %{"agent" => "operator", "from" => "2", "to" => "1"})

    assert ["Model", "openai:gpt-5-mini", @model, "Changed"] in panel(
             reversed,
             :revision_comparison
           ).rows

    expect(Runtime, :agent_status, fn "operator" -> {:error, :unavailable} end)
    expect(Agents, :history, 2, fn "operator" -> {:error, :unavailable} end)
    unavailable = Contexts.load(:agents, %{"agent" => "operator"})

    for id <- [:agent_runtime, :revision_history, :revision_comparison] do
      assert panel(unavailable, id).state == :unavailable
    end
  end

  test "uses owner scope and cursors for room details and policies" do
    stub(Accounts, :owner, fn -> {:ok, %{id: "owner"}} end)
    stub(Runtime, :configuration_status, fn -> %{reply_worker_running?: true} end)
    stub(Chat, :reply_work_counts, fn -> {:ok, %{pending: 1}} end)
    stub(Chat, :reply_work, fn :next_retry_at -> {:ok, @stored_ms} end)

    room = %{
      id: "room",
      kind: :group,
      status: :active,
      inserted_at: @stored_at,
      revision: 2,
      access: :private,
      participants: [%{id: "owner"}],
      agents: [%{agent_id: "operator", response_policy: :always}],
      text: "private message"
    }

    expect(Chat, :list_rooms, fn {:human, "owner"}, [limit: 25, after: "first"] ->
      {:ok, %{rooms: [room], next: "second"}}
    end)

    expect(Chat, :get_room, fn {:human, "owner"}, "room" -> {:ok, room} end)

    panels = Contexts.load(:chat, %{"after" => "first", "room" => "room"})

    assert panel(panels, :rooms).links == [
             {"First page", "/admin/chat"},
             {"Next page", "/admin/chat?after=second"}
           ]

    assert panel(panels, :reply_work).rows == [["Pending", 1]]
    assert ["Next eligible reply", "2026-12-01 12:00:00 UTC"] in panel(panels, :reply_worker).rows
    assert ["Participants", 1] in panel(panels, :room_details).rows
    assert ["Agent IDs", "operator"] in panel(panels, :room_details).rows

    assert panel(panels, :room_policies).rows == [
             [{:navigate, "/admin/agents?agent=operator", "operator"}, "Always"]
           ]

    refute inspect(panels) =~ room.text

    expect(Chat, :list_rooms, fn {:human, "owner"}, [limit: 25, after: ""] ->
      {:error, :unavailable}
    end)

    expect(Chat, :reply_work, fn :next_retry_at -> {:ok, 0} end)
    panels = Contexts.load(:chat, %{"after" => String.duplicate("x", 256)})
    assert panel(panels, :rooms).state == :unavailable
    assert ["Next eligible reply", "Now"] in panel(panels, :reply_worker).rows

    expect(Accounts, :owner, fn -> {:ok, nil} end)
    expect(Chat, :reply_work, fn :next_retry_at -> {:ok, nil} end)
    panels = Contexts.load(:chat, %{})
    assert panel(panels, :rooms).message == "No owner account is set up."
    assert ["Next eligible reply", "No pending replies"] in panel(panels, :reply_worker).rows

    expect(Accounts, :owner, fn -> {:error, :database_unavailable} end)
    expect(Chat, :reply_work, fn :next_retry_at -> {:error, :database_unavailable} end)
    panels = Contexts.load(:chat, %{})
    assert panel(panels, :rooms).state == :unavailable
    assert ["Next eligible reply", "Unavailable"] in panel(panels, :reply_worker).rows
  end

  test "shows source and model scan results without exposing credentials" do
    assessment = %{
      models: [%{provider: "openai"}, %{provider: "openai"}],
      findings: [
        %{kind: :provider, id: :openai, name: "OpenAI"},
        %{kind: :provider, id: :other, name: "Other"},
        %{kind: :harness, id: :harness, name: "Fixture harness", status: :ready},
        %{kind: :local_llm, id: :ollama, name: "Ollama", status: :ready, model_count: 2}
      ],
      local_servers: [
        %{id: :ollama, name: "Ollama", ready: true, models: ["known", "unknown"]},
        %{id: :other, name: "Offline", ready: false, models: ["ignored"]}
      ]
    }

    expect(Inference, :provider_statuses, fn -> [%{id: :openai, source: :stored}] end)
    expect(Inference, :scan, fn -> assessment end)
    expect(LLMDB, :model, fn {:ollama, "known"} -> {:ok, %{}} end)
    expect(LLMDB, :model, fn {:ollama, "unknown"} -> {:error, :unknown_model} end)

    assert Contexts.check?(:inference)
    assert [scan, local] = Contexts.check_panels(:inference, Contexts.check(:inference))
    assert ["OpenAI", "Provider", "Credential configured", "Stored", 2] in scan.rows
    assert ["Other", "Provider", "Catalog listed", "—", 0] in scan.rows
    assert ["Fixture harness", "Harness", "Ready", "—", "—"] in scan.rows
    assert ["Ollama", "Local llm", "Ready", "—", 2] in scan.rows
    assert local.rows == [["Ollama", "ollama:known", "Yes"], ["Ollama", "ollama:unknown", "No"]]

    assert [%{state: :empty}, %{message: "No local server reported models."}] =
             Contexts.check_panels(
               :inference,
               {:ok, {%{findings: [], models: [], local_servers: []}, %{}}}
             )

    assert [%{state: :pending}, %{state: :pending}] = Contexts.check_panels(:inference, :pending)

    assert [%{state: :unavailable}, %{state: :unavailable}] =
             Contexts.check_panels(:inference, {:error, :unavailable})
  end

  test "uses the 24-hour trend default and reports capped groups, model aliases and usage" do
    stub(Inference, :provider_statuses, fn ->
      [
        %{name: "OpenAI", source: :environment, env_var: "OPENAI_API_KEY", model_count: 2},
        %{name: "Other", source: :missing}
      ]
    end)

    stub(Inference, :list_model_aliases, fn -> {:ok, %{"admin_test" => @model}} end)

    expect(Inference, :list_usage, fn 25 ->
      {:ok,
       [
         %{
           inserted_at: @stored_at,
           operation: :generate,
           model: @model,
           status: :ok,
           total_tokens: 5,
           duration_us: 8_000
         },
         %{
           inserted_at: @stored_at,
           operation: :generate,
           model: @model,
           status: :error,
           total_tokens: nil,
           duration_us: nil
         }
       ]}
    end)

    expect(Inference, :usage_trends, fn from, to ->
      assert DateTime.diff(to, from, :second) == 86_400

      {:ok,
       for index <- 1..101 do
         %{
           provider: nil,
           model: "model-#{index}",
           requests: 2,
           errors: 1,
           cancelled: 0,
           tokens: 5,
           measured_tokens: 1,
           average_us: Decimal.new("8000"),
           max_us: 8_000
         }
       end}
    end)

    expect(Agents, :operator_version, fn ->
      {:ok, %{saved: %{model: @model, reasoning_effort: :low}}}
    end)

    expect(Settings, :get, fn "dictation.model" -> {:ok, "openai:whisper-1"} end)
    expect(Inference, :dictation_model, fn -> %{model: "openai:whisper-1"} end)

    panels = Contexts.load(:inference, %{"window" => "invalid"})
    assert panel(panels, :model_aliases).rows == [["admin_test", @model]]
    assert ["Saved Operator model", @model] in panel(panels, :inference_config).rows

    assert ["Effective dictation model", "openai:whisper-1"] in panel(panels, :inference_config).rows

    assert panel(panels, :providers).rows == [["OpenAI", "OPENAI_API_KEY", "Environment", 2]]
    assert [_, [_, "Generate", @model, "Error", "—", "—"]] = panel(panels, :inference_usage).rows

    trends = panel(panels, :inference_trends)
    assert length(trends.rows) == 100
    assert hd(trends.rows) == ["Unresolved", "model-1", 2, 1, 0, 5, 1, "8.0 ms", "8.0 ms"]
    assert List.last(trends.rows) |> Enum.at(1) == "model-100"
    assert trends.description =~ "Showing the top 100 groups"
    assert {"Last 24 hours", "/admin/inference?window=24h", true} in trends.windows

    expect(Inference, :list_usage, fn 25 -> {:error, :unavailable} end)

    expect(Inference, :usage_trends, fn from, to ->
      assert DateTime.diff(to, from, :second) == 3_600
      {:error, :unavailable}
    end)

    expect(Agents, :operator_version, fn -> {:error, :agent_not_found} end)
    expect(Settings, :get, fn "dictation.model" -> {:error, :setting_not_found} end)
    expect(Inference, :dictation_model, fn -> nil end)

    panels = Contexts.load(:inference, %{"window" => "1h"})
    assert panel(panels, :inference_trends).state == :unavailable
    assert ["Saved Operator model", "Not configured"] in panel(panels, :inference_config).rows
    assert ["Saved dictation model", "Not configured"] in panel(panels, :inference_config).rows
    assert ["Effective dictation model", "Off"] in panel(panels, :inference_config).rows
  end

  test "shows Realm profile and access data and preserves inspection errors" do
    profile = %{
      id: "profile",
      name: "Read only",
      provider: "local",
      config: %{"access" => "read_only"}
    }

    realm = %{
      id: "files",
      profile_id: "profile",
      config: %{"access" => "read_write"},
      archived: false
    }

    stub(Realm, :list_profiles, fn -> {:ok, [profile]} end)
    stub(Realm, :list, fn -> {:ok, [realm]} end)

    expect(Realm, :inspection, fn ^realm, ^profile ->
      {:ok, %{access: :read_only, tree: :readable}}
    end)

    assert [
             %{rows: [["files", "profile", "read_write", "Read only", "Readable", "No"]]},
             %{rows: [["profile", "Read only", "local", "read_only"]]}
           ] = Contexts.load(:realm, %{})

    expect(Realm, :inspection, fn ^realm, ^profile -> {:error, :unavailable} end)

    assert %{rows: [["files", "profile", "read_write", "Unavailable", "Unavailable", "No"]]} =
             Contexts.load(:realm, %{}) |> panel(:realms)

    expect(Realm, :list_profiles, fn -> {:error, :unavailable} end)
    reject(&Realm.list/0)
    assert [%{state: :unavailable}, %{state: :unavailable}] = Contexts.load(:realm, %{})
  end

  test "shows total Runtime load and filters resident links by partition and ID" do
    stub(Runtime, :configuration_status, fn -> runtime_configuration() end)

    stub(Runtime, :list_agent_instances, fn _ -> {:ok, %{instances: [], next: nil}} end)

    stub(Runtime, :resident_agents, fn ->
      {:ok,
       [
         %{id: "operator", partition: "Agents", residency: :active, ready?: true},
         %{
           id: "room",
           partition: "Chat",
           residency: :unavailable,
           queue_depth: 2,
           active_turn_id: "reply_active"
         }
       ]}
    end)

    panels = Contexts.load(:runtime, %{"partition" => "chat", "id" => "room"})

    assert panel(panels, :resident_load).rows == [
             ["Agents", 1, 1, 0, 0, 0],
             ["Chat", 1, 0, 1, 2, 1]
           ]

    assert %{
             rows: [
               [
                 {:navigate, "/admin/chat?room=room", "room"},
                 "Chat",
                 _,
                 "Unavailable",
                 _,
                 _,
                 2,
                 {:navigate, "/admin/traces?turn=reply_active", "reply_active"}
               ]
             ],
             links: [{"Clear instance filter", "/admin/runtime?partition=chat"}]
           } = panel(panels, :residents)

    assert %{rows: [[{:navigate, "/admin/agents?agent=operator", "operator"} | _]]} =
             Contexts.load(:runtime, %{"partition" => "agents"}) |> panel(:residents)

    assert %{state: :empty} = Contexts.load(:runtime, %{"id" => "missing"}) |> panel(:residents)

    expect(Runtime, :resident_agents, fn -> {:error, :runtime_unavailable} end)

    assert [_, %{id: :instances, state: :empty}, %{state: :unavailable}, %{state: :unavailable}] =
             Contexts.load(:runtime, %{})
  end

  test "redacts arbitrary setting values and shows owner precedence and upgrade defaults" do
    stub(Runtime, :configuration_status, fn -> runtime_configuration() end)

    stub(System, :configuration, fn ->
      %{autostart?: true, upgrade_worker_running?: false}
    end)

    stub(System, :upgrade_status, fn -> %{automatic?: true} end)
    stub(Accounts, :owner, fn -> {:ok, %{id: "owner"}} end)

    stub(Settings, :list, fn ->
      {:ok,
       %{
         "onboarding.completed" => true,
         "private.count" => 3,
         "private.feature" => true,
         "private.list" => ["secret"],
         "private.object" => %{"password" => "secret"}
       }}
    end)

    stub(Settings, :list_for_user, fn "owner" ->
      {:ok,
       %{"onboarding.completed" => false, "private.empty" => nil, "private.text" => "secret"}}
    end)

    expect(Settings, :get, fn "updates.automatic_checks" -> {:error, :setting_not_found} end)
    panels = Contexts.load(:settings, %{})

    assert ["Automatic upgrade checks", "Yes", "—", "Built-in default" | _] =
             Enum.find(
               panel(panels, :configuration_sources).rows,
               &(hd(&1) == "Automatic upgrade checks")
             )

    assert panel(panels, :effective_settings).rows == [
             ["onboarding.completed", "Yes", "No", "Owner"],
             ["private.count", "Number", "—", "System"],
             ["private.empty", "—", "Empty", "Owner"],
             ["private.feature", "Boolean", "—", "System"],
             ["private.list", "List", "—", "System"],
             ["private.object", "Object", "—", "System"],
             ["private.text", "—", "Text", "Owner"]
           ]

    expect(Settings, :get, fn "updates.automatic_checks" -> {:ok, false} end)
    expect(Accounts, :owner, fn -> {:error, :unavailable} end)
    panels = Contexts.load(:settings, %{})
    assert panel(panels, :effective_settings).state == :unavailable

    assert ["Automatic upgrade checks", "No", "—", "System setting" | _] =
             Enum.find(
               panel(panels, :configuration_sources).rows,
               &(hd(&1) == "Automatic upgrade checks")
             )

    expect(Settings, :get, fn "updates.automatic_checks" -> {:error, :unavailable} end)
    expect(Accounts, :owner, fn -> {:ok, nil} end)
    panels = Contexts.load(:settings, %{})

    assert ["onboarding.completed", "Yes", "—", "System"] in panel(panels, :effective_settings).rows

    assert ["Automatic upgrade checks", "—", "—", "Unavailable" | _] =
             Enum.find(
               panel(panels, :configuration_sources).rows,
               &(hd(&1) == "Automatic upgrade checks")
             )
  end

  test "shows storage health, migration state and failed and successful checkpoint samples" do
    expect(Storage, :object_storage_enabled?, fn -> true end)
    expect(Storage, :health, fn -> {:ok, %{enabled: true, encryption: "AES256"}} end)
    assert Contexts.check?(:storage)

    assert [%{rows: [["Status", "Reachable"], ["Encryption", "AES256"]]}] =
             Contexts.check_panels(:storage, Contexts.check(:storage))

    assert [%{rows: [["Status", "Disabled"]]}] =
             Contexts.check_panels(:storage, {:ok, %{enabled: false}})

    assert [%{state: :unavailable}] = Contexts.check_panels(:storage, {:error, :unreachable})

    expect(Storage, :checkpoint_adapter, fn -> {Jidoka.Storage.Checkpoints, []} end)

    expect(Storage, :object_storage_configuration, fn ->
      %{enabled?: false, region: nil, encryption: nil}
    end)

    expect(Storage, :target, fn -> :desktop end)
    expect(Storage, :repo, fn -> Jidoka.Repo end)
    expect(Storage, :data_layer, fn -> AshSqlite.DataLayer end)
    expect(Storage, :migration_status, fn -> {:ok, [{:up, 12, "add_rooms"}]} end)

    expect(Storage, :checkpoint_usage, fn ->
      {:ok, %{count: 3, bytes: nil, largest_bytes: nil}}
    end)

    expect(Agents, :definition_counts, fn -> {:ok, %{agent_count: 2, revision_count: 3}} end)

    work = fn id, sid ->
      %{id: id, session_id: sid, agent_id: "agent", status: "done", failure: nil}
    end

    expect(Chat, :inspect_reply_work, fn :recent ->
      {:ok,
       [
         work.("turn-1", "ok"),
         work.("duplicate", "ok"),
         work.("turn-2", "missing"),
         work.("turn-3", "unreadable"),
         %{work.("failed", "excluded") | failure: "failed"}
       ]}
    end)

    expect(Runtime, :session_trace, fn "agent", "ok" ->
      {:ok, %{id: "ok", updated_at: @stored_ms, checkpoint_head_bytes: 80}}
    end)

    expect(Runtime, :session_trace, fn "agent", "missing" -> {:error, :session_not_found} end)
    expect(Runtime, :session_trace, fn "agent", "unreadable" -> {:error, :invalid_checkpoint} end)

    expect(Chat, :reply_missing_references, fn ->
      {:ok,
       [
         %{
           id: "turn-2",
           room_id: "room",
           agent_id: "agent",
           room_missing?: false,
           trigger_missing?: true
         }
       ]}
    end)

    panels = Contexts.load(:storage, %{})
    assert panel(panels, :migrations).rows == [[12, "add_rooms", "Up"]]

    assert panel(panels, :checkpoint_usage).rows == [
             ["Checkpoint records", 3],
             ["Total stored bytes", 0],
             ["Largest record in bytes", 0]
           ]

    assert [
             [
               {:navigate, "/admin/traces?session=ok", "ok"},
               80,
               "2026-12-01 12:00:00 UTC",
               _,
               "Readable",
               _
             ],
             [
               "missing",
               "—",
               "—",
               "—",
               "Missing",
               {:navigate, "/admin/traces?turn=turn-2", "View Turn"}
             ],
             ["unreadable", "—", "—", "—", "Unreadable", _]
           ] = panel(panels, :checkpoint_sample).rows

    assert panel(panels, :missing_references).rows == [
             [{:navigate, "/admin/traces?turn=turn-2", "turn-2"}, "room", "agent", "No", "Yes"]
           ]
  end

  test "shows startup state and the most recent service events with optional Turn links" do
    expect(Agents, :definition_counts, fn -> {:error, :unavailable} end)

    expect(System, :configuration, fn ->
      %{autostart?: true, upgrade_source_configured?: false, upgrade_worker_running?: true}
    end)

    expect(System, :upgrade_status, fn ->
      %{
        installed: "1.0.0",
        automatic?: true,
        status: :available,
        last_checked_at: DateTime.to_unix(@stored_at),
        update: %{version: "2.0.0"}
      }
    end)

    expect(System, :admin_events, fn :services ->
      for index <- 1..51 do
        %{
          at: @stored_ms,
          service: :chat,
          stage: :retry_scheduled,
          turn_id: if(index == 51, do: "reply_active"),
          reason: index
        }
      end
    end)

    panels = Contexts.load(:system, %{})
    assert ["Definition storage", "Unavailable"] in panel(panels, :system_status).rows
    assert ["Available version", "2.0.0"] in panel(panels, :upgrade_status).rows
    assert ["Last checked", "2026-12-01 12:00:00 UTC"] in panel(panels, :upgrade_status).rows
    rows = panel(panels, :service_history).rows
    assert length(rows) == 50

    assert [
             _,
             "Chat",
             "Retry scheduled",
             {:navigate, "/admin/traces?turn=reply_active", "reply_active"},
             51
           ] = hd(rows)

    assert [_, "Chat", "Retry scheduled", "—", 2] = List.last(rows)
  end

  defp panel(panels, id), do: Enum.find(panels, &(&1.id == id))

  defp revision(model) do
    %{
      name: "Operator",
      model: %{"model" => model},
      capabilities: [],
      plugins: [],
      realm_plugins: []
    }
  end

  defp runtime_configuration do
    %{
      namespace: "jidoka/runtime/v1",
      persistence: nil,
      enabled?: true,
      enabled_source: :environment,
      runtime_running?: true,
      reply_worker_running?: false
    }
  end
end
