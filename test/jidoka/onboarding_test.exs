defmodule Jidoka.OnboardingTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Onboarding
  alias Jidoka.Onboarding.{Domain, Snapshot, State}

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

  describe "durable workflow" do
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

      assert {:ok, %Snapshot{phase: :provisioning, connection_verified_at: verified_at}} =
               Onboarding.mark_connection_verified()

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

      assert {:error, :invalid_transition} = Onboarding.mark_connection_verified()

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

  defp register_owner do
    strategy =
      AshAuthentication.Info.strategy!(
        Jidoka.Accounts.User,
        Jidoka.Authentication.strategy()
      )

    params = %{
      "email" => "owner-#{System.unique_integer([:positive])}@example.test",
      "password" => "correct horse battery staple"
    }

    params =
      if strategy.confirmation_required? do
        Map.put(params, "password_confirmation", "correct horse battery staple")
      else
        params
      end

    AshAuthentication.Strategy.action(strategy, :register, params)
  end
end
