defmodule Jidoka.Onboarding.ContractsTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.{Accounts, Agents, Authentication, Inference, Onboarding, Settings, Storage}
  alias Jidoka.Accounts.User

  @owner %User{id: "owner-1", node_owner: true}
  @completion "onboarding.completed"
  @draft "onboarding.operator_name"
  @model "openai:gpt-5-mini"

  setup do
    stub(Accounts, :owner, fn -> {:ok, @owner} end)
    stub(Settings, :resolve, fn @completion, [default: false] -> {:ok, false} end)
    stub(Authentication, :profile, fn -> :hosted end)
    :ok
  end

  test "grants setup access until completion and requires the owner on hosted discovery" do
    assert Onboarding.access(:onboarding, nil) == :allow
    assert Onboarding.access(:mcp, nil) == {:deny, :setup_required}
    assert Onboarding.access(:scan, nil) == {:deny, :owner_required}
    assert Onboarding.access(:scan, @owner) == :allow
    assert Onboarding.access(:owner_mutation, %{@owner | id: "other"}) == {:deny, :owner_required}

    assert Onboarding.access(:owner_mutation, %{@owner | node_owner: false}) ==
             {:deny, :owner_required}

    assert Onboarding.access(:unknown, @owner) == {:deny, :access_denied}

    stub(Settings, :resolve, fn @completion, [default: false] -> {:ok, true} end)
    assert Onboarding.access(:protected, nil) == :allow
    assert Onboarding.access(:onboarding, @owner) == {:deny, :already_complete}
    assert Onboarding.access(:scan, @owner) == {:deny, :already_complete}
    assert Onboarding.access(:owner_mutation, @owner) == {:deny, :already_complete}
  end

  test "permits registration only before an owner exists and local registration only on Desktop" do
    assert Onboarding.access(:registration, nil) == {:deny, :registration_closed}

    assert Onboarding.claim_local_owner("First Owner", "owner@example.test") ==
             {:error, :local_device_required}

    stub(Accounts, :owner, fn -> {:ok, nil} end)
    assert Onboarding.access(:registration, nil) == :allow

    stub(Authentication, :profile, fn -> :desktop end)
    assert Onboarding.access(:scan, nil) == :allow

    assert Onboarding.claim_local_owner(nil, "owner@example.test") ==
             {:error, :invalid_owner_name}

    assert Onboarding.claim_local_owner(" ", "owner@example.test") ==
             {:error, :invalid_owner_name}

    assert Onboarding.claim_local_owner("First Owner", nil) == {:error, :invalid_owner_email}
    assert Onboarding.claim_local_owner("First Owner", "owner") == {:error, :invalid_owner_email}

    expect(Accounts, :claim_local_owner, fn "First Owner", "owner@example.test" ->
      {:ok, @owner}
    end)

    assert Onboarding.claim_local_owner(" First Owner ", "OWNER@example.test ") == {:ok, @owner}

    stub(Settings, :resolve, fn @completion, [default: false] -> {:ok, true} end)
    assert Onboarding.access(:local_registration, nil) == {:deny, :registration_closed}
  end

  test "shows the owner draft and completed Agent without exposing the draft to other callers" do
    stub(Settings, :resolve, fn
      @completion, [default: false] -> {:ok, false}
      @draft, [default: "Jido"] -> {:ok, "Desk"}
    end)

    assert {:ok,
            %{
              owner?: true,
              owner_registered?: true,
              completed?: false,
              can_scan?: true,
              default_name: "Desk",
              agent_id: nil
            }} = Onboarding.status(@owner)

    assert {:ok, %{owner?: false, can_scan?: false, default_name: "Jido"}} =
             Onboarding.status(nil)

    stub(Settings, :resolve, fn
      @completion, [default: false] -> {:ok, true}
      @draft, [default: "Jido"] -> {:ok, ""}
    end)

    expect(Agents, :operator, fn -> {:ok, %{id: "operator"}} end)
    expect(Agents, :operator, fn -> {:error, :agent_not_found} end)

    assert {:ok,
            %{completed?: true, agent_id: "operator", default_name: "Jido", can_scan?: false}} =
             Onboarding.status(@owner)

    assert {:ok, %{completed?: true, agent_id: nil}} = Onboarding.status(nil)
  end

  test "returns a safe denial when completion cannot be read" do
    stub(Settings, :resolve, fn @completion, _opts -> {:ok, "broken"} end)
    assert Onboarding.status(@owner) == {:error, :settings_storage_error}
    assert Onboarding.access(:protected, @owner) == {:deny, :access_denied}

    stub(Settings, :resolve, fn @completion, _opts -> {:error, :settings_storage_error} end)
    assert Onboarding.providers(@owner) == {:error, :access_denied}
  end

  test "returns only text model options and public fields during discovery" do
    opts = [refresh?: false]

    expect(Inference, :scan, fn [model_filter: filter, refresh?: false] ->
      assert filter.(%{execution: %{text: true}})
      refute filter.(%{execution: %{text: false}})
      assert filter.(%{execution: %{}, capabilities: %{}})
      refute filter.(%{execution: %{embed: true}, capabilities: %{}})
      refute filter.(%{execution: %{}, capabilities: %{chat: false}})

      %{
        models: [
          %{
            id: @model,
            provider: "openai",
            provider_name: "OpenAI",
            source: :stored,
            private: "value"
          }
        ],
        recommendation: %{model: @model}
      }
    end)

    assert Onboarding.scan(@owner, opts) ==
             {:ok,
              %{
                models: [
                  %{id: @model, provider: "openai", provider_name: "OpenAI", source: :stored}
                ],
                recommended_model: @model
              }}

    assert Onboarding.scan(nil, opts) == {:error, :owner_required}
  end

  test "allows only the owner to change credentials and saves a normalized draft name" do
    statuses = [%{id: :openai, status: :configured}]
    expect(Inference, :provider_statuses, fn -> statuses end)

    expect(Inference, :put_provider_credential, fn "openai", "test-key" ->
      {:error, :credential_storage_error}
    end)

    expect(Settings, :put, fn @draft, "Jido", [updated_by: "owner-1"] -> :ok end)

    expect(Settings, :put, fn @draft, "Desk", [updated_by: "owner-1"] ->
      {:error, :settings_storage_error}
    end)

    assert Onboarding.providers(@owner) == {:ok, statuses}
    assert Onboarding.put_credential(nil, "openai", "test-key") == {:error, :owner_required}

    assert Onboarding.put_credential(@owner, "openai", "test-key") ==
             {:error, :credential_storage_error}

    assert Onboarding.put_name(@owner, "  ") == {:ok, "Jido"}
    assert Onboarding.put_name(@owner, " Desk ") == {:error, :settings_storage_error}

    for invalid <- [nil, <<255>>, String.duplicate("a", 201)] do
      assert Onboarding.put_name(@owner, invalid) == {:error, :invalid_agent_name}
    end
  end

  test "checks the owner and selected model before writing any setup state" do
    reject(Storage, :repo, 0)
    expect(Inference, :verify, fn @model, [timeout: 100] -> {:error, :unavailable} end)

    assert Onboarding.finish(nil, "Desk", @model, []) == {:error, :owner_required}

    for invalid <- [nil, "", <<255>>, String.duplicate("a", 256)] do
      assert Onboarding.finish(@owner, "Desk", invalid, []) == {:error, :invalid_model}
    end

    assert Onboarding.finish(@owner, "Desk", @model, timeout: 100) == {:error, :unavailable}
  end

  test "installs the verified model and writes completion in one transaction" do
    repo = Storage.repo()
    expect(repo, :transact, fn transaction -> transaction.() end)
    expect(Inference, :verify, fn @model, [] -> :ok end)
    expect(Agents, :install_operator, fn "Desk", @model -> {:ok, %{id: "operator"}} end)
    expect(Settings, :put, fn @completion, true, [updated_by: "owner-1"] -> :ok end)

    assert Onboarding.finish(@owner, " Desk ", @model, []) == {:ok, %{agent_id: "operator"}}
  end

  test "returns the current Operator for a completed setup without repeating the probe" do
    reject(Inference, :verify, 2)
    stub(Settings, :resolve, fn @completion, [default: false] -> {:ok, true} end)
    expect(Agents, :operator, fn -> {:ok, %{id: "operator"}} end)
    expect(Agents, :operator, fn -> {:error, :agent_not_found} end)
    expect(Agents, :operator, fn -> {:error, :agent_storage_error} end)

    assert Onboarding.finish(@owner, "Other", nil, []) == {:ok, %{agent_id: "operator"}}
    assert Onboarding.finish(@owner, "Other", nil, []) == {:error, :already_complete}
    assert Onboarding.finish(@owner, "Other", nil, []) == {:error, :agent_storage_error}
  end
end
