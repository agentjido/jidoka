defmodule Jidoka.AccountsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Accounts
  alias Jidoka.Accounts.User

  test "returns nil when the owner slot is empty" do
    assert {:ok, nil} = Accounts.owner()
  end

  test "claims and returns the owner with a complete Ash user" do
    assert {:ok, claimed} =
             Accounts.claim_local_owner("Local Owner", "owner@example.test")

    assert Accounts.owner?(claimed)
    assert claimed.name == "Local Owner"
    assert to_string(claimed.email) == "owner@example.test"
    assert is_binary(claimed.hashed_password)

    assert {:ok, owner} = Accounts.owner()
    assert owner.id == claimed.id
    assert owner.name == "Local Owner"
    assert is_binary(owner.hashed_password)
    assert %DateTime{} = owner.inserted_at
    assert %DateTime{} = owner.updated_at
  end

  test "keeps node ownership separate from future hosted users" do
    first_member =
      Ash.Seed.seed!(User, %{
        node_owner: false,
        email: "first-member@example.test",
        name: "First Member",
        hashed_password: "not-used"
      })

    second_member =
      Ash.Seed.seed!(User, %{
        node_owner: false,
        email: "second-member@example.test",
        name: "Second Member",
        hashed_password: "not-used"
      })

    refute Accounts.owner?(first_member)
    refute Accounts.owner?(second_member)
    assert {:ok, nil} = Accounts.owner()

    assert {:ok, owner} =
             Accounts.claim_local_owner("Local Owner", "owner@example.test")

    assert Accounts.owner?(owner)
    assert owner.id not in [first_member.id, second_member.id]
  end

  test "does not report owner_exists for a different identity conflict" do
    Ash.Seed.seed!(User, %{
      node_owner: false,
      email: "shared@example.test",
      name: "Member",
      hashed_password: "not-used"
    })

    assert {:error, :accounts_storage_error} =
             Accounts.claim_local_owner("Local Owner", "shared@example.test")

    assert {:ok, nil} = Accounts.owner()
  end

  test "returns owner_exists after the owner slot is claimed" do
    assert {:ok, first} =
             Accounts.claim_local_owner("First Owner", "first@example.test")

    assert {:error, :owner_exists} =
             Accounts.claim_local_owner("Second Owner", "second@example.test")

    assert {:ok, owner} = Accounts.owner()
    assert owner.id == first.id
  end

  test "returns an input error when Ash rejects a local owner" do
    assert {:error, :invalid_owner} = Accounts.claim_local_owner("", "owner@example.test")

    assert {:ok, nil} = Accounts.owner()
  end

  test "maps concurrent owner claims to one success and one owner_exists error" do
    claims = [
      {"First Owner", "first@example.test"},
      {"Second Owner", "second@example.test"}
    ]

    results =
      claims
      |> Enum.map(fn {name, email} ->
        Task.async(fn -> Accounts.claim_local_owner(name, email) end)
      end)
      |> Task.await_many(15_000)

    assert Enum.count(results, &match?({:ok, %User{}}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :owner_exists})) == 1
  end

  test "updates the owner name through the Accounts boundary" do
    assert {:ok, owner} =
             Accounts.claim_local_owner("Old Name", "owner@example.test")

    assert {:ok, updated} = Accounts.set_name(owner, "New Name")
    assert updated.name == "New Name"

    assert {:ok, reloaded} = Accounts.owner()
    assert reloaded.name == "New Name"
  end

  test "returns an input error when Ash rejects a name update" do
    assert {:ok, owner} =
             Accounts.claim_local_owner("Old Name", "owner@example.test")

    assert {:error, :invalid_name} = Accounts.set_name(owner, "")

    assert {:ok, reloaded} = Accounts.owner()
    assert reloaded.name == "Old Name"
  end
end
