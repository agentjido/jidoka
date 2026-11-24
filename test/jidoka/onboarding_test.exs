defmodule Jidoka.OnboardingTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.{Inference, Onboarding, Settings}
  alias Jidoka.Accounts.User
  alias Jidoka.Onboarding.{Access, Snapshot}

  @model "openai:gpt-5-mini"
  @connection %{
    source: :environment,
    provider: "openai",
    model: @model
  }

  describe "transient Guide Agent" do
    test "starts without an onboarding database record" do
      assert {:ok, %Snapshot{} = snapshot} = Onboarding.initialize()
      assert snapshot.phase == :welcome
      assert snapshot.agent_name == "Jido"
      refute snapshot.owner_registered?
      refute Onboarding.complete?()
      assert {:ok, %{}} = Settings.list()
    end

    test "owns the workflow state and conversation" do
      assert {:ok, %Snapshot{phase: :welcome}} = Onboarding.start("Ada")

      assert {:ok, %Snapshot{phase: :owner_required}} =
               Onboarding.record_scan(@connection)

      assert {:ok, guide} = Onboarding.guide()
      assert guide.state.fsm.current == :owner_registration
      assert guide.state.agent_name == "Ada"
      assert guide.state.connection == @connection

      assert Enum.map(guide.state.conversation, & &1["event"]) == [
               "scan_started",
               "scan_succeeded"
             ]

      assert {:ok, settings} = Settings.list()
      refute Map.has_key?(settings, "onboarding.completed")
      refute Enum.any?(Map.keys(settings), &String.starts_with?(&1, "onboarding."))
    end

    test "a Guide Agent reset discards active workflow state" do
      assert {:ok, _snapshot} = Onboarding.start("Temporary")
      assert {:ok, _snapshot} = Onboarding.record_scan(@connection)
      assert {:ok, _guide} = Onboarding.reset_guide()

      assert {:ok, snapshot} = Onboarding.snapshot()
      assert snapshot.phase == :welcome
      assert snapshot.agent_name == "Jido"
      assert snapshot.connection == nil
      assert snapshot.started_at == nil
    end
  end

  describe "global access policy" do
    test "uses only completion, owner, user, and profile facts" do
      owner = %User{node_owner: true}

      assert {:deny, :setup_required} =
               Access.decide(:protected, false, false, nil, :desktop)

      assert :allow = Access.decide(:onboarding, false, false, nil, :desktop)
      assert :allow = Access.decide(:registration, false, false, nil, :desktop)
      assert :allow = Access.decide(:scan, false, false, nil, :desktop)
      assert {:deny, :owner_required} = Access.decide(:scan, false, false, nil, :hosted)
      assert :allow = Access.decide(:scan, false, true, owner, :hosted)

      assert :allow = Access.decide(:protected, true, true, owner, :desktop)
      assert :allow = Access.decide(:mcp, true, true, owner, :hosted)

      assert {:deny, :already_complete} =
               Access.decide(:onboarding, true, true, owner, :desktop)

      assert {:deny, :registration_closed} =
               Access.decide(:registration, false, true, nil, :desktop)
    end

    test "the global setting is the durable completion authority" do
      assert {:ok, _owner} = register_owner()
      assert :ok = Settings.put("onboarding.completed", true)

      assert Onboarding.complete?()
      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.snapshot()
      assert :allow = Onboarding.access(:protected)
      assert {:deny, :already_complete} = Onboarding.access(:onboarding)

      assert :ok = Settings.put("onboarding.completed", false)
      refute Onboarding.complete?()
      assert {:ok, %Snapshot{phase: :welcome}} = Onboarding.snapshot()
      assert {:deny, :setup_required} = Onboarding.access(:protected)
    end
  end

  describe "owner and model setup" do
    test "claims the owner and advances the Guide Agent" do
      assert {:ok, _snapshot} = Onboarding.start("Ada")
      assert {:ok, _snapshot} = Onboarding.record_scan(@connection)

      assert {:ok, %{owner: owner, snapshot: snapshot}} =
               Onboarding.claim_local_owner("Local Owner", "OWNER@EXAMPLE.TEST")

      assert owner.name == "Local Owner"
      assert to_string(owner.email) == "owner@example.test"
      assert snapshot.phase == :provisioning
      assert snapshot.owner_registered?
      assert snapshot.owner_name == "Local Owner"
      assert snapshot.owner_email == "owner@example.test"

      assert {:ok, snapshot} = Onboarding.confirm_connection(snapshot.connection)
      assert %DateTime{} = snapshot.connection_confirmed_at
    end

    test "requires a connection after an owner-only scan" do
      assert {:ok, _owner} = register_owner()
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, %Snapshot{phase: :connection_required, connection: nil}} =
               Onboarding.record_scan(nil)

      assert {:ok, %Snapshot{phase: :provisioning}} =
               Onboarding.select_connection(@connection)
    end

    test "probes the configured model before completing setup" do
      assert :ok = prepare_selected_onboarding("Ada")
      caller = self()

      assert {:ok, %Snapshot{connection_verified_at: %DateTime{}}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [@model] end,
                 probe: fn @model ->
                   send(caller, :probed)
                   :ok
                 end
               )

      assert_received :probed
      assert {:ok, %{}} = Inference.list_model_aliases()
      assert {:ok, %Snapshot{phase: :complete}} = Onboarding.finish_setup()
      assert {:ok, []} = Jidoka.list_agent_definitions()
    end

    test "reuses verification and preserves model aliases on retry" do
      assert :ok = prepare_selected_onboarding("Ada")

      assert {:ok, %Snapshot{connection_verified_at: %DateTime{} = verified_at}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [@model] end,
                 probe: fn @model -> :ok end
               )

      assert :ok = Inference.configure_model("quick-chat", "anthropic:claude-haiku-4-5")

      assert {:ok, %Snapshot{connection_verified_at: ^verified_at}} =
               Onboarding.verify_connection(
                 available_models: fn _opts -> [@model] end,
                 probe: fn _model -> flunk("verified model was probed again") end
               )

      assert {:ok, %{"quick-chat" => "anthropic:claude-haiku-4-5"}} =
               Inference.list_model_aliases()
    end

    test "does not keep secrets or raw scan fields" do
      secret = "unique-onboarding-secret"
      assert {:ok, _snapshot} = Onboarding.start("Jido")

      assert {:ok, snapshot} =
               Onboarding.record_scan(%{
                 source: :environment,
                 provider: "openai",
                 model: @model,
                 api_key: secret,
                 raw_scan: %{value: secret}
               })

      assert {:ok, guide} = Onboarding.guide()
      serialized = inspect({snapshot, guide}, limit: :infinity)
      refute serialized =~ secret

      for forbidden <- [:api_key, :password, :raw_scan, :scan_output, :session_id] do
        refute Map.has_key?(guide.state, forbidden)
        refute serialized =~ Atom.to_string(forbidden)
      end
    end
  end

  defp prepare_selected_onboarding(name) do
    with {:ok, _snapshot} <- Onboarding.start(name),
         {:ok, _snapshot} <- Onboarding.record_scan(@connection),
         {:ok, _owner} <- register_owner(),
         {:ok, %Snapshot{phase: :provisioning}} <- Onboarding.reconcile_owner(),
         {:ok, %Snapshot{connection: connection}} <- Onboarding.snapshot(),
         {:ok, %Snapshot{connection_confirmed_at: %DateTime{}}} <-
           Onboarding.confirm_connection(connection) do
      :ok
    end
  end

  defp register_owner, do: JidokaWeb.ConnCase.register_incomplete_user()
end
