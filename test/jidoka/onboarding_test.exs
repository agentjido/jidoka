defmodule Jidoka.OnboardingTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Onboarding
  alias Jidoka.Onboarding.{Access, Connection, Domain, Snapshot, State}
  alias Jidoka.Sessions.Session

  describe "initialization" do
    test "creates one fixed global state and returns a sanitized snapshot" do
      assert {:ok, %Snapshot{} = snapshot} = Onboarding.initialize()
      assert snapshot.phase == :welcome
      assert snapshot.agent_name == "Jido"
      refute snapshot.owner_registered?

      assert {:ok, [%State{id: "global"}]} =
               Ash.read(State, domain: Domain, authorize?: false)
    end

    test "concurrent initialization is idempotent" do
      results =
        1..8
        |> Task.async_stream(fn _ -> Onboarding.initialize() end,
          ordered: false,
          max_concurrency: 8
        )
        |> Enum.to_list()

      assert Enum.all?(results, fn
               {:ok, {:ok, %Snapshot{phase: :welcome}}} -> true
               _other -> false
             end)

      assert {:ok, states} = Ash.read(State, domain: Domain, authorize?: false)
      assert [%State{id: "global"}] = states
    end
  end

  describe "global access policy" do
    test "denies product and MCP access until the global workflow is complete" do
      snapshot = %Snapshot{phase: :welcome, agent_name: "Jido", owner_registered?: false}

      assert {:deny, :setup_required} = Access.decide(:protected, snapshot, nil, :desktop)
      assert {:deny, :setup_required} = Access.decide(:mcp, snapshot, nil, :desktop)
      assert :allow = Access.decide(:onboarding, snapshot, nil, :desktop)
      assert :allow = Access.decide(:registration, snapshot, nil, :desktop)
    end

    test "allows public Desktop scans but requires the owner for Hosted scans" do
      snapshot = %Snapshot{phase: :welcome, agent_name: "Jido", owner_registered?: false}
      owner = %Jidoka.Accounts.User{account_slot: "owner"}

      assert :allow = Access.decide(:scan, snapshot, nil, :desktop)
      assert {:deny, :owner_required} = Access.decide(:scan, snapshot, nil, :hosted)
      assert :allow = Access.decide(:scan, snapshot, owner, :hosted)
    end

    test "closes registration after the one owner exists" do
      snapshot = %Snapshot{phase: :owner_required, agent_name: "Jido", owner_registered?: true}

      assert {:deny, :registration_closed} =
               Access.decide(:registration, snapshot, nil, :desktop)
    end

    test "allows only protected product and MCP access after completion" do
      snapshot = %Snapshot{phase: :complete, agent_name: "Jido", owner_registered?: true}

      assert :allow = Access.decide(:protected, snapshot, nil, :desktop)
      assert :allow = Access.decide(:mcp, snapshot, nil, :desktop)
      assert {:deny, :already_complete} = Access.decide(:onboarding, snapshot, nil, :desktop)

      assert {:deny, :registration_closed} =
               Access.decide(:registration, snapshot, nil, :desktop)
    end

    test "fails closed for an unknown access surface or profile" do
      snapshot = %Snapshot{phase: :welcome, agent_name: "Jido", owner_registered?: false}

      assert {:deny, :access_denied} = Access.decide(:unknown, snapshot, nil, :desktop)
      assert {:deny, :access_denied} = Access.decide(:scan, snapshot, nil, :unknown)
    end
  end

  describe "connection value contract" do
    test "normalizes supported sources and compares durable attributes" do
      assert {:ok, local} =
               Connection.normalize(%{
                 "source" => " LOCAL ",
                 "provider" => :OLLAMA,
                 "model" => :llama3
               })

      assert local == %{source: :local, provider: "ollama", model: "llama3"}

      state = struct(State, Connection.attributes(local))
      assert Connection.present?(state)
      assert Connection.matches?(state, local)
      refute Connection.matches?(state, nil)

      empty = struct(State, Connection.attributes(nil))
      refute Connection.present?(empty)
      assert Connection.matches?(empty, nil)
    end

    test "rejects unsupported and malformed connection values" do
      for value <- [
            :invalid,
            %{source: :unknown, provider: "openai", model: "model"},
            %{source: 1, provider: "openai", model: "model"},
            %{source: :stored, provider: "", model: "model"},
            %{source: :stored, provider: 1, model: "model"},
            %{source: :stored, provider: "openai", model: ""},
            %{
              source: :stored,
              provider: String.duplicate("p", 256),
              model: "model"
            },
            %{
              source: :stored,
              provider: "openai",
              model: String.duplicate("m", 513)
            }
          ] do
        assert {:error, :invalid_connection} = Connection.normalize(value)
      end
    end
  end

  describe "durable workflow" do
    test "normalizes the default name and rejects invalid names" do
      assert {:ok, %Snapshot{agent_name: "Jido"}} = Onboarding.start()
      assert {:ok, %Snapshot{agent_name: "Jido"}} = Onboarding.start(nil)

      assert {:error, :invalid_transition} = Onboarding.start("Another")
      assert {:error, :invalid_agent_name} = Onboarding.start(String.duplicate("a", 201))
      assert {:error, :invalid_agent_name} = Onboarding.start(:invalid)
    end

    test "contains scanner exceptions and throws" do
      assert {:error, :scan_failed} =
               Onboarding.scan(
                 scan: %{harnesses: [], local_llms: []},
                 available_models: fn _opts -> raise "contained" end,
                 provider_sources: %{}
               )

      assert {:error, :scan_failed} =
               Onboarding.scan(
                 scan: %{harnesses: [], local_llms: []},
                 available_models: fn _opts -> throw(:contained) end,
                 provider_sources: %{}
               )
    end

    test "connection commands reject missing and malformed choices" do
      assert {:error, :invalid_connection} = Onboarding.select_connection(nil)
      assert {:error, :invalid_connection} = Onboarding.select_connection(%{})
      assert {:error, :owner_required} = Onboarding.reset_connection()
      assert {:error, :invalid_transition} = Onboarding.provision_agent()
    end

    test "advances through a configured connection and preserves durable progress" do
      assert {:ok, %Snapshot{phase: :welcome, started_at: started_at}} =
               Onboarding.start("  Ada  ")

      assert %DateTime{} = started_at

      assert {:ok,
              %Snapshot{
                phase: :owner_required,
                agent_name: "Ada",
                scan_completed_at: scan_completed_at,
                connection: %{source: :environment, provider: "anthropic", model: model}
              }} =
               Onboarding.record_scan(%{
                 source: :environment,
                 provider: "  ANTHROPIC ",
                 model: "  anthropic:claude-sonnet-4-5  "
               })

      assert %DateTime{} = scan_completed_at
      assert model == "anthropic:claude-sonnet-4-5"

      assert {:ok, user} = register_owner()

      assert {:ok,
              %Snapshot{
                phase: :provisioning,
                owner_registered?: true,
                connection: %{provider: "anthropic"}
              }} = Onboarding.snapshot()

      assert {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} =
               confirm_selected_connection()

      assert {:ok, %Snapshot{phase: :provisioning, connection_verified_at: verified_at}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> ["anthropic:claude-sonnet-4-5"] end,
                 probe: fn "anthropic:claude-sonnet-4-5" -> :ok end
               )

      assert %DateTime{} = verified_at

      assert {:ok, %Snapshot{phase: :complete, completed_at: completed_at}} =
               Onboarding.complete()

      assert %DateTime{} = completed_at
      assert Onboarding.complete?()

      assert {:ok, audited_owner} =
               Ash.get(Jidoka.Accounts.User, user.id,
                 domain: Jidoka.Accounts.Domain,
                 authorize?: false
               )

      assert %DateTime{} = audited_owner.onboarding_completed_at

      assert {:ok, %Snapshot{phase: :complete, completed_at: ^completed_at}} =
               Onboarding.snapshot()

      assert {:ok, %Snapshot{phase: :complete, completed_at: ^completed_at}} =
               Onboarding.complete()
    end

    test "reconciles an owner after a scan without a connection" do
      assert {:ok, %Snapshot{phase: :welcome}} = Onboarding.start("Jido")

      assert {:ok, %Snapshot{phase: :owner_required, connection: nil}} =
               Onboarding.record_scan(nil)

      assert {:ok, _user} = register_owner()

      assert {:ok, %Snapshot{phase: :connection_required, owner_registered?: true}} =
               Onboarding.snapshot()

      assert {:ok,
              %Snapshot{
                phase: :provisioning,
                connection: %{source: :stored, provider: "openai", model: "openai:gpt-5-mini"}
              }} =
               Onboarding.select_connection(%{
                 source: :stored,
                 provider: "OpenAI",
                 model: "openai:gpt-5-mini"
               })
    end

    test "rejects stale transitions and keeps the completed state stable" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")
      assert {:ok, _snapshot} = Onboarding.record_scan(nil)

      assert {:error, :invalid_transition} =
               Onboarding.record_scan(%{
                 source: :stored,
                 provider: "openai",
                 model: "openai:gpt-5-mini"
               })

      assert {:error, :invalid_transition} = Onboarding.verify_connection()

      assert {:ok, _user} = register_owner()
      assert {:ok, %Snapshot{phase: :connection_required}} = Onboarding.snapshot()

      assert {:error, :invalid_transition} = Onboarding.start("Another name")
      assert {:error, :invalid_transition} = Onboarding.complete()
      refute Onboarding.complete?()
    end

    test "repeated valid transitions are idempotent" do
      assert {:ok, first} = Onboarding.start("Jido")
      assert {:ok, second} = Onboarding.start("Jido")
      assert first.started_at == second.started_at

      assert {:ok, first_scan} = Onboarding.record_scan(nil)
      assert {:ok, second_scan} = Onboarding.record_scan(nil)
      assert first_scan.scan_completed_at == second_scan.scan_completed_at
    end

    test "connection reset is idempotent and verified choices are immutable" do
      model = "openai:gpt-5-mini"
      assert :ok = prepare_selected_onboarding("Jido", model)

      assert {:ok, %Snapshot{phase: :provisioning}} =
               Onboarding.select_connection(%{
                 source: :environment,
                 provider: "openai",
                 model: model
               })

      assert {:ok, %Snapshot{phase: :connection_required}} = Onboarding.reset_connection()
      assert {:ok, %Snapshot{phase: :connection_required}} = Onboarding.reset_connection()

      selected = %{source: :stored, provider: "openai", model: model}
      assert {:ok, %Snapshot{phase: :provisioning}} = Onboarding.select_connection(selected)

      assert {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} =
               Onboarding.confirm_connection(selected)

      assert {:error, :invalid_transition} = Onboarding.provision_agent()

      assert {:ok, %Snapshot{connection_verified_at: %DateTime{}}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [model] end,
                 probe: fn ^model -> :ok end
               )

      assert {:ok, %Snapshot{phase: :provisioning}} =
               Onboarding.select_connection(selected)

      assert {:error, :invalid_transition} =
               Onboarding.select_connection(%{
                 source: :stored,
                 provider: "openai",
                 model: "openai:different"
               })

      assert {:error, :invalid_transition} = Onboarding.reset_connection()
    end

    test "owner loss is reported at each protected connection milestone" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")
      assert {:ok, _snapshot} = Onboarding.record_scan(nil)
      assert {:ok, _owner} = register_owner()
      assert {:ok, %Snapshot{phase: :connection_required}} = Onboarding.snapshot()

      assert {:ok, _result} =
               Ecto.Adapters.SQL.query(
                 Jidoka.Storage.Database.repo(),
                 "DELETE FROM jidoka_users",
                 []
               )

      connection = %{source: :stored, provider: "openai", model: "openai:gpt-5-mini"}
      assert {:error, :owner_required} = Onboarding.select_connection(connection)
      assert {:error, :owner_required} = Onboarding.reset_connection()
    end

    test "concurrent repeated transitions return the durable milestone" do
      start_results =
        1..8
        |> Task.async_stream(fn _index -> Onboarding.start("Jido") end,
          ordered: false,
          max_concurrency: 8
        )
        |> Enum.to_list()

      assert Enum.all?(start_results, fn
               {:ok, {:ok, %Snapshot{started_at: %DateTime{}}}} -> true
               _other -> false
             end)

      scan_results =
        1..8
        |> Task.async_stream(fn _index -> Onboarding.record_scan(nil) end,
          ordered: false,
          max_concurrency: 8
        )
        |> Enum.to_list()

      assert Enum.all?(scan_results, fn
               {:ok, {:ok, %Snapshot{scan_completed_at: %DateTime{}}}} -> true
               _other -> false
             end)

      assert {:ok, _user} = register_owner()
      assert {:ok, %Snapshot{phase: :connection_required}} = Onboarding.snapshot()

      connection = %{source: :stored, provider: "openai", model: "openai:gpt-5-mini"}

      selection_results =
        1..8
        |> Task.async_stream(fn _index -> Onboarding.select_connection(connection) end,
          ordered: false,
          max_concurrency: 8
        )
        |> Enum.to_list()

      assert Enum.all?(selection_results, fn
               {:ok, {:ok, %Snapshot{phase: :provisioning, connection: ^connection}}} -> true
               _other -> false
             end)
    end
  end

  describe "model selection and verification" do
    test "selects and confirms one model in one operation" do
      recommendation = %{
        source: :environment,
        provider: "openai",
        model: "openai:gpt-5-mini"
      }

      selected = %{
        source: :local,
        provider: "ollama",
        model: "ollama:qwen3:8b"
      }

      assert {:ok, _snapshot} = Onboarding.start("Jido")
      assert {:ok, _snapshot} = Onboarding.record_scan(recommendation)

      assert {:ok, snapshot} = Onboarding.choose_connection(selected)
      assert snapshot.phase == :owner_required
      assert snapshot.connection == selected
      assert %DateTime{} = snapshot.connection_confirmed_at

      assert {:ok, repeated} = Onboarding.choose_connection(selected)
      assert repeated.connection_confirmed_at == snapshot.connection_confirmed_at
    end

    test "claims the local owner and advances the confirmed connection atomically" do
      connection = %{
        source: :environment,
        provider: "openai",
        model: "openai:gpt-5-mini"
      }

      assert {:ok, _snapshot} = Onboarding.start("Jido")
      assert {:ok, snapshot} = Onboarding.record_scan(connection)
      assert {:ok, _snapshot} = Onboarding.confirm_connection(snapshot.connection)

      assert {:ok, %{owner: owner, snapshot: snapshot}} =
               Onboarding.claim_local_owner("Local Owner", "OWNER@EXAMPLE.TEST")

      assert owner.name == "Local Owner"
      assert to_string(owner.email) == "owner@example.test"
      assert snapshot.phase == :provisioning
      assert snapshot.owner_registered?
      assert snapshot.owner_name == "Local Owner"
      assert snapshot.owner_email == "owner@example.test"

      assert {:error, :invalid_transition} =
               Onboarding.claim_local_owner("Second Owner", "second@example.test")
    end

    test "claims the local owner without a model and opens connection setup" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, %Snapshot{phase: :owner_required, connection: nil}} =
               Onboarding.record_scan(nil)

      assert {:ok, %{owner: owner, snapshot: snapshot}} =
               Onboarding.claim_local_owner("Local Owner", "owner@example.test")

      assert owner.name == "Local Owner"
      assert snapshot.phase == :connection_required
      assert snapshot.owner_registered?
      assert snapshot.connection == nil
    end

    test "claims an ownerless provisioning state left by the earlier registration flow" do
      connection = %{
        source: :environment,
        provider: "openai",
        model: "openai:gpt-5-mini"
      }

      assert {:ok, _snapshot} = Onboarding.start("Jido")
      assert {:ok, snapshot} = Onboarding.record_scan(connection)
      assert {:ok, _snapshot} = Onboarding.confirm_connection(snapshot.connection)
      assert {:ok, [%State{} = state]} = Ash.read(State, domain: Domain, authorize?: false)

      assert {:ok, %State{phase: :provisioning}} =
               state
               |> Ash.Changeset.for_update(:owner_with_connection, %{})
               |> Ash.update(domain: Domain, authorize?: false)

      assert {:ok, %{owner: owner, snapshot: snapshot}} =
               Onboarding.claim_local_owner("Local Owner", "owner@example.test")

      assert owner.name == "Local Owner"
      assert snapshot.phase == :provisioning
      assert snapshot.owner_registered?
    end

    test "desktop can replace the scan choice before owner registration" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, %Snapshot{phase: :owner_required}} =
               Onboarding.record_scan(%{
                 source: :environment,
                 provider: "openai",
                 model: "openai:gpt-5-mini"
               })

      replacement = %{
        source: :local,
        provider: "ollama",
        model: "ollama:qwen3:8b"
      }

      assert {:ok,
              %Snapshot{
                phase: :owner_required,
                connection: ^replacement,
                connection_confirmed_at: nil
              }} = Onboarding.select_connection(replacement)
    end

    test "a scan advances immediately when the owner already exists" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")
      assert {:ok, _user} = register_owner()

      assert {:ok, result} =
               Onboarding.scan(
                 scan: %{harnesses: [], local_llms: []},
                 available_models: fn _opts -> [] end,
                 provider_sources: %{}
               )

      assert result.snapshot.phase == :connection_required
      assert result.snapshot.owner_registered?
    end

    test "a harness-only scan stays incomplete and stores no connection" do
      secret = "raw-harness-secret"
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, result} =
               Onboarding.scan(
                 scan: %{
                   harnesses: [
                     %{
                       id: :codex,
                       name: secret,
                       installed: true,
                       ready: true,
                       authenticated: true,
                       version: secret
                     }
                   ],
                   local_llms: []
                 },
                 available_models: fn _opts -> [] end,
                 provider_sources: %{}
               )

      assert result.snapshot.phase == :owner_required
      assert result.snapshot.connection == nil
      assert result.recommendation == nil
      assert [%{kind: :harness, name: "Codex"}] = result.findings
      refute inspect(result) =~ secret
    end

    test "the configured fast model is stored and only advances after a live probe" do
      model = "anthropic:claude-sonnet-4-5"
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, result} =
               Onboarding.scan(
                 scan: %{harnesses: [], local_llms: []},
                 available_models: fn _opts -> ["openai:gpt-5-mini", model] end,
                 model_aliases: %{fast: model},
                 provider_sources: %{anthropic: :environment, openai: :stored}
               )

      assert result.snapshot.connection == %{
               source: :environment,
               provider: "anthropic",
               model: model
             }

      assert result.models == [
               %{id: "openai:gpt-5-mini", provider: "openai", source: :stored},
               %{id: model, provider: "anthropic", source: :environment}
             ]

      assert {:ok, _user} = register_owner()
      assert {:ok, %Snapshot{phase: :provisioning}} = Onboarding.snapshot()

      assert {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} =
               confirm_selected_connection()

      assert {:error, :rate_limited} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [model] end,
                 probe: fn ^model -> {:error, :rate_limited} end
               )

      assert {:ok, %Snapshot{connection_verified_at: nil}} = Onboarding.snapshot()

      assert {:ok, %Snapshot{connection_verified_at: %DateTime{}}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [model] end,
                 probe: fn ^model -> :ok end
               )

      assert {:ok, ^model} = Jidoka.Inference.configured_model(:fast)
    end

    test "an incompatible selected model can be replaced and completed" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, _snapshot} =
               Onboarding.record_scan(%{
                 source: :stored,
                 provider: "openai",
                 model: "openai:unknown"
               })

      assert {:ok, _user} = register_owner()
      assert {:ok, %Snapshot{phase: :provisioning}} = Onboarding.snapshot()

      assert {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} =
               confirm_selected_connection()

      assert {:error, :incompatible_model} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [] end,
                 probe: fn _model -> flunk("probe must not run") end
               )

      assert {:ok, %Snapshot{connection_verified_at: nil}} = Onboarding.snapshot()

      assert {:ok, %Snapshot{phase: :connection_required, connection: nil}} =
               Onboarding.reset_connection()

      replacement = %{
        source: :stored,
        provider: "openai",
        model: "openai:gpt-5-mini"
      }

      assert {:ok, %Snapshot{phase: :provisioning, connection: ^replacement}} =
               Onboarding.select_connection(replacement)

      assert {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} =
               Onboarding.confirm_connection(replacement)

      assert {:ok, %Snapshot{connection_verified_at: %DateTime{}}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [replacement.model] end,
                 probe: fn model when model == replacement.model -> :ok end
               )

      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.complete()
    end

    test "the owner can choose another model before verification" do
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, _snapshot} =
               Onboarding.record_scan(%{
                 source: :environment,
                 provider: "anthropic",
                 model: "anthropic:claude-sonnet-4-5"
               })

      assert {:ok, _user} = register_owner()
      assert {:ok, %Snapshot{phase: :provisioning}} = Onboarding.snapshot()

      replacement = %{
        source: :stored,
        provider: "openai",
        model: "openai:gpt-5-mini"
      }

      assert {:ok, %Snapshot{phase: :provisioning, connection: ^replacement}} =
               Onboarding.select_connection(replacement)
    end

    test "concurrent verification probes the selected model once" do
      parent = self()
      model = "openai:gpt-5-mini"
      assert :ok = prepare_selected_onboarding("Jido", model)

      options = [
        available_models: fn _opts -> [model] end,
        probe: fn ^model ->
          send(parent, {:probe_started, self()})

          receive do
            :release_probe -> :ok
          end
        end
      ]

      tasks = for _index <- 1..2, do: Task.async(fn -> Onboarding.verify_connection(options) end)

      assert_receive {:probe_started, probe_pid}
      refute_receive {:probe_started, _other_pid}, 50
      send(probe_pid, :release_probe)

      assert Enum.all?(tasks, fn task ->
               match?({:ok, %Snapshot{connection_verified_at: %DateTime{}}}, Task.await(task))
             end)
    end
  end

  describe "permanent Jido Agent provisioning" do
    test "completion creates the selected Jido Agent once without a session or checkpoint" do
      model = "anthropic:claude-sonnet-4-5"
      assert :ok = prepare_verified_onboarding("Ada", model)

      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.complete()
      assert {:ok, agent} = Jidoka.get_agent("jido")
      assert agent.name == "Ada"
      assert agent.stored.enabled
      assert agent.stored.activation == :lazy

      assert get_in(agent.stored.document, [
               "definition",
               "definition",
               "plugins",
               Elixir.Access.at(0),
               "data",
               "config",
               "model"
             ]) == model

      assert {:ok, events} = Jidoka.agent_event_history("jido")
      assert Enum.map(events, & &1.event_type) == ["agent.created", "agent.enabled"]
      assert {:ok, [_definition]} = Jidoka.agent_definition_history("jido")
      assert Ash.count!(Session, domain: Jidoka.Sessions.Domain, authorize?: false) == 0
      assert {:ok, []} = Jidoka.Storage.Checkpoints.records()

      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.complete()
      assert {:ok, ^events} = Jidoka.agent_event_history("jido")
      assert Ash.count!(Session, domain: Jidoka.Sessions.Domain, authorize?: false) == 0
      assert {:ok, []} = Jidoka.Storage.Checkpoints.records()
    end

    test "a retry enables a matching Agent left by a partial provision" do
      model = "openai:gpt-5-mini"
      assert :ok = prepare_verified_onboarding("Jido", model)

      assert {:ok, document} =
               Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
                 id: "jido",
                 name: "Jido",
                 model: model
               })

      assert {:ok, %{stored: %{enabled: false}}} = Jidoka.create_agent(document)

      assert {:ok, %{stored: %{enabled: true}}} = Onboarding.provision_agent()
      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.complete()

      assert {:ok, events} = Jidoka.agent_event_history("jido")
      assert Enum.map(events, & &1.event_type) == ["agent.created", "agent.enabled"]
      assert {:ok, [_definition]} = Jidoka.agent_definition_history("jido")
      assert {:ok, []} = Jidoka.Storage.Checkpoints.records()
    end

    test "a stale disabled Jido definition is revised before completion" do
      model = "openai:gpt-5-mini"
      assert :ok = prepare_verified_onboarding("Anchor", model)

      assert {:ok, stale} =
               Jidoka.Capabilities.instantiate_agent("jidoka/agents/react", %{
                 id: "jido",
                 name: "Old name",
                 model: "openai:gpt-4o-mini"
               })

      assert {:ok, _agent} = Jidoka.create_agent(stale)

      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.complete()
      assert {:ok, agent} = Jidoka.get_agent("jido")
      assert agent.name == "Anchor"
      assert agent.stored.enabled

      assert get_in(agent.stored.document, [
               "definition",
               "definition",
               "plugins",
               Elixir.Access.at(0),
               "data",
               "config",
               "model"
             ]) == model

      assert {:ok, events} = Jidoka.agent_event_history("jido")

      assert Enum.map(events, & &1.event_type) == [
               "agent.created",
               "agent.revised",
               "agent.enabled"
             ]

      assert {:ok, [_original, _selected]} = Jidoka.agent_definition_history("jido")
      assert {:ok, []} = Jidoka.Storage.Checkpoints.records()
    end

    test "concurrent completion creates one Jido event stream" do
      assert :ok = prepare_verified_onboarding("Jido", "openai:gpt-5-mini")

      results =
        1..4
        |> Task.async_stream(fn _index -> Onboarding.complete() end,
          ordered: false,
          max_concurrency: 4
        )
        |> Enum.to_list()

      assert Enum.all?(results, fn
               {:ok, {:ok, %Snapshot{phase: :complete}}} -> true
               _other -> false
             end)

      assert {:ok, events} = Jidoka.agent_event_history("jido")
      assert Enum.map(events, & &1.event_type) == ["agent.created", "agent.enabled"]
      assert {:ok, [_definition]} = Jidoka.agent_definition_history("jido")
      assert {:ok, []} = Jidoka.Storage.Checkpoints.records()
    end
  end

  test "serialized coordinator state has no secret or raw scan fields" do
    secret = "u1-unique-secret-value"

    assert {:ok, _snapshot} = Onboarding.start("Jido")

    assert {:ok, snapshot} =
             Onboarding.record_scan(%{
               source: :environment,
               provider: "anthropic",
               model: "anthropic:claude-sonnet-4-5",
               api_key: secret,
               raw_scan: %{environment_value: secret}
             })

    assert {:ok, state} = Ash.get(State, "global", domain: Domain, authorize?: false)

    snapshot_keys = snapshot |> Map.from_struct() |> Map.keys()
    resource_keys = State |> Ash.Resource.Info.attributes() |> Enum.map(& &1.name)
    serialized = inspect({snapshot, state}, limit: :infinity)

    refute serialized =~ secret

    for forbidden <- [
          :api_key,
          :password,
          :hashed_password,
          :raw_scan,
          :scan_output,
          :environment_values,
          :session_id
        ] do
      refute forbidden in snapshot_keys
      refute forbidden in resource_keys
      refute serialized =~ Atom.to_string(forbidden)
    end
  end

  defp register_owner, do: JidokaWeb.ConnCase.register_incomplete_user()

  defp prepare_selected_onboarding(name, model) do
    with {:ok, _snapshot} <- Onboarding.start(name),
         {:ok, _snapshot} <-
           Onboarding.record_scan(%{
             source: :environment,
             provider: model |> String.split(":", parts: 2) |> hd(),
             model: model
           }),
         {:ok, _owner} <- JidokaWeb.ConnCase.register_incomplete_user(),
         {:ok, %Snapshot{phase: :provisioning}} <- Onboarding.reconcile_owner(),
         {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} <-
           confirm_selected_connection() do
      :ok
    end
  end

  defp confirm_selected_connection do
    with {:ok, %Snapshot{connection: connection}} <- Onboarding.snapshot() do
      Onboarding.confirm_connection(connection)
    end
  end

  defp prepare_verified_onboarding(name, model) do
    with :ok <- prepare_selected_onboarding(name, model),
         {:ok, _snapshot} <-
           Onboarding.verify_connection(
             available_models: fn _opts -> [model] end,
             probe: fn ^model -> :ok end
           ) do
      :ok
    end
  end
end
