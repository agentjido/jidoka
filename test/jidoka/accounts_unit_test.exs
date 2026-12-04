defmodule Jidoka.AccountsUnitTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Domain, IdentityBinding, LinkCredential, User}

  @moduletag :unit

  @owner %User{id: "owner-1", email: "owner@example.test", node_owner: true}
  @binding %IdentityBinding{
    id: "492e1b52-79c3-4dfb-b540-69f2dc74377a",
    user_id: "owner-1",
    strategy: "host:example",
    subject: "subject"
  }
  @options [domain: Domain, authorize?: false]

  test "returns an owner or a stable storage error and rejects invalid account updates" do
    expect(Ash, :read_one, fn %{resource: User, action: %{name: :owner}}, @options ->
      {:error, :unavailable}
    end)

    assert Accounts.owner() == {:error, :accounts_storage_error}

    expect(Ash, :read_one, fn %{resource: User}, @options -> {:ok, nil} end)
    assert Accounts.claim_local_owner("", "invalid-email") == {:error, :invalid_owner}
    assert Accounts.set_name(@owner, "") == {:error, :invalid_name}

    expect(Ash, :update, fn changeset, @options ->
      assert changeset.action.name == :set_name
      assert Ash.Changeset.get_attribute(changeset, :name) == "New name"
      {:ok, %{@owner | name: "New name"}}
    end)

    assert {:ok, %User{name: "New name"}} = Accounts.set_name(@owner, "New name")
  end

  test "handles a racing owner claim without masking unrelated storage errors" do
    expect(Ash, :read_one, fn %{resource: User}, @options -> {:ok, nil} end)
    expect(Ash, :read_one, fn %{resource: User}, @options -> {:ok, @owner} end)
    expect(Ash, :read_one, fn %{resource: User}, @options -> {:ok, nil} end)
    expect(Ash, :read_one, fn %{resource: User}, @options -> {:ok, nil} end)

    expect(Ash, :create, 2, fn changeset, @options ->
      assert changeset.action.name == :claim_local_owner
      {:error, :write_failed}
    end)

    assert Accounts.claim_local_owner("Owner", "owner@example.test") == {:error, :owner_exists}

    assert Accounts.claim_local_owner("Owner", "owner@example.test") ==
             {:error, :accounts_storage_error}
  end

  test "binds a matching owner, resolves the binding, and reports revocation" do
    stub(Ash, :read_one, fn
      %{resource: User}, @options -> {:ok, @owner}
      %{resource: IdentityBinding}, @options -> {:ok, @binding}
    end)

    assert Jidoka.bind_host_owner("example", "subject", "other@example.test") ==
             {:error, :owner_binding_failed}

    expect(Ash, :create, fn IdentityBinding, attrs, @options ->
      assert attrs == %{strategy: "host:example", subject: "subject", user_id: "owner-1"}
      {:ok, @binding}
    end)

    assert Jidoka.bind_host_owner("example", "subject", "OWNER@example.test") ==
             {:ok, "492e1b52-79c3-4dfb-b540-69f2dc74377a"}

    expect(Ash, :create, fn IdentityBinding, _attrs, @options -> {:error, :duplicate} end)

    assert Jidoka.bind_host_owner("example", "subject", "owner@example.test") ==
             {:ok, "492e1b52-79c3-4dfb-b540-69f2dc74377a"}

    assert Accounts.resolve_host_owner("example", "subject") ==
             {:ok, @owner, "492e1b52-79c3-4dfb-b540-69f2dc74377a"}

    expect(Ash, :update, fn @binding, %{revoked_at: %DateTime{} = at}, opts ->
      assert opts[:action] == :revoke
      {:ok, %{@binding | revoked_at: at}}
    end)

    expect(Phoenix.PubSub, :broadcast, fn Jidoka.PubSub,
                                          "identity-binding:492e1b52-79c3-4dfb-b540-69f2dc74377a",
                                          :link_credential_revoked ->
      :ok
    end)

    assert :ok = Jidoka.revoke_host_owner("example", "subject")

    stub(Ash, :read_one, fn %{resource: IdentityBinding}, @options -> {:ok, nil} end)
    assert Accounts.resolve_host_owner("example", "subject") == {:error, :unauthorized}
    assert Jidoka.revoke_host_owner("example", "subject") == {:error, :not_found}
  end

  test "stores only the digest of an issued credential and enforces the transport" do
    stub(Ash, :read_one, fn
      %{resource: User}, @options -> {:ok, @owner}
      %{resource: IdentityBinding}, @options -> {:ok, @binding}
    end)

    expect(Ash, :create, fn LinkCredential, attrs, @options ->
      assert attrs.owner_id == @owner.id
      assert attrs.binding_id == @binding.id

      assert Map.keys(attrs) |> Enum.sort() ==
               [:binding_id, :digest, :expires_at, :grants, :id, :label, :owner_id, :transport]

      send(self(), {:written, attrs})
      {:ok, struct!(LinkCredential, attrs)}
    end)

    assert {:error, :unauthorized} =
             Accounts.issue_link_credential("another-owner", nil, "Local", "mcp", [])

    assert {:ok, %{token: token, id: id, transport: "mcp"} = issued} =
             Accounts.issue_link_credential(@owner.id, @binding.id, "Local", "mcp", ["chat.read"])

    assert_received {:written, %{id: ^id} = attrs}
    refute Map.has_key?(issued, :digest)
    assert DateTime.diff(issued.expires_at, DateTime.utc_now(), :day) in 29..30

    record = struct!(LinkCredential, attrs)

    stub(Ash, :read_one, fn
      %{resource: LinkCredential}, @options -> {:ok, record}
      %{resource: User}, @options -> {:ok, @owner}
      %{resource: IdentityBinding}, @options -> {:ok, @binding}
    end)

    assert Accounts.link_credential_active?(id)

    assert Accounts.authenticate_link_credential(token, "mcp") ==
             {:ok, Map.delete(issued, :token)}

    assert Accounts.authenticate_link_credential(token, "websocket") == {:error, :unauthorized}

    stub(Ash, :read_one, fn %{resource: LinkCredential}, @options ->
      {:ok, %{record | expires_at: ~U[2000-01-01 00:00:00Z]}}
    end)

    refute Accounts.link_credential_active?(id)
    assert Accounts.authenticate_link_credential(token, "mcp") == {:error, :unauthorized}
  end

  test "counts only host bindings and hides private fields from listed credentials" do
    record = %LinkCredential{
      id: "credential",
      owner_id: @owner.id,
      digest: <<12>>,
      label: "Local"
    }

    expect(Ash, :read, fn %{resource: IdentityBinding}, @options ->
      {:ok,
       [@binding, %{@binding | id: "381e1d52-79c3-4dfb-b540-69f2dc74377a", strategy: "github"}]}
    end)

    expect(Ash, :count, fn %{resource: LinkCredential, filter: filter}, @options ->
      assert inspect(filter) =~ @binding.id
      refute inspect(filter) =~ "381e1d52-79c3-4dfb-b540-69f2dc74377a"
      {:ok, 2}
    end)

    assert Accounts.owner_access_counts(@owner.id) ==
             {:ok, %{host_bindings: 1, link_credentials: 2}}

    expect(Ash, :read_one, fn %{resource: User}, @options -> {:ok, @owner} end)
    expect(Ash, :read, fn %{resource: LinkCredential}, @options -> {:ok, [record]} end)

    assert {:ok, [%{label: "Local"} = summary]} = Accounts.list_link_credentials(@owner.id, nil)
    refute Map.has_key?(summary, :digest)
  end

  test "revokes a matching Link credential and publishes the revocation" do
    record = %LinkCredential{id: "credential", owner_id: @owner.id, binding_id: @binding.id}

    stub(Ash, :read_one, fn
      %{resource: User}, @options -> {:ok, @owner}
      %{resource: IdentityBinding}, @options -> {:ok, @binding}
      %{resource: LinkCredential}, @options -> {:ok, record}
    end)

    expect(Ash, :update, fn ^record, %{revoked_at: %DateTime{} = at}, opts ->
      assert opts[:action] == :revoke
      {:ok, %{record | revoked_at: at}}
    end)

    expect(Phoenix.PubSub, :broadcast, fn Jidoka.PubSub,
                                          "link-credential:credential",
                                          :link_credential_revoked ->
      :ok
    end)

    assert :ok = Accounts.revoke_link_credential(@owner.id, @binding.id, record.id)

    stub(Ash, :read_one, fn
      %{resource: User}, @options ->
        {:ok, @owner}

      %{resource: IdentityBinding}, @options ->
        {:ok, %{@binding | revoked_at: DateTime.utc_now()}}
    end)

    assert Accounts.revoke_link_credential(@owner.id, @binding.id, record.id) ==
             {:error, :not_found}

    assert Accounts.list_link_credentials(@owner.id, @binding.id) == {:error, :unauthorized}
  end
end
