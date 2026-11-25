defmodule JidokaWeb.LinkCredentialTest do
  use Jidoka.StorageCase, async: false

  alias JidokaLink, as: Link
  alias Jidoka.Accounts.{Domain, LinkCredential}

  test "a credential issued through a host binding uses the owner and ends on withdrawal" do
    assert {:ok, binding_id} = Jidoka.bind_host_owner("pickle", "account-1", "owner@pickle.test")

    assert {:ok, owner, ^binding_id} = Link.authentication({:host_owner, "pickle", "account-1"})
    assert {:error, :unauthorized} = Link.authentication({:host_owner, "pickle", "account-2"})

    scope = %{Link.authentication({:scope, owner}) | binding_id: binding_id}

    attributes = %{
      "label" => "Pickle client",
      "transport" => "link",
      "grants" => %{"chat.rooms.list" => [owner.id]}
    }

    assert {:ok, %{id: id, token: token}} =
             Link.authentication({:issue_link_credential, scope, attributes})

    assert {:ok, [summary]} = Link.authentication({:list_link_credentials, scope})
    assert summary.id == id
    refute Map.has_key?(summary, :token)
    refute Map.has_key?(summary, :digest)
    assert {:error, :unauthorized} = Link.authentication({:external_context, token, "mcp"})

    assert {:ok, context} = JidokaWeb.LinkSocket.connect(%{connect_info: %{auth_token: token}})
    assert context.principal == {:human, owner.id}
    assert context.grants == MapSet.new([{"chat.rooms.list", owner.id}])
    assert {:ok, socket} = JidokaWeb.LinkSocket.init(context)

    assert :ok = Jidoka.revoke_host_owner("pickle", "account-1")
    assert_receive :link_credential_revoked

    assert {:stop, :normal, ^socket} =
             JidokaWeb.LinkSocket.handle_info(:link_credential_revoked, socket)

    assert :ok = JidokaWeb.LinkSocket.terminate(:normal, socket)
    assert :error = JidokaWeb.LinkSocket.connect(%{connect_info: %{auth_token: token}})
    assert {:error, :unauthorized} = Link.authentication({:host_owner, "pickle", "account-1"})
  end

  test "the database stores the digest and the transport rejects an expired credential" do
    owner = create_test_owner!()
    scope = Link.authentication({:scope, owner})

    input = %{
      "label" => "Expiring client",
      "transport" => "link",
      "grants" => %{"chat.rooms.list" => [owner.id]}
    }

    assert {:ok, %{id: id, token: token}} =
             Link.authentication({:issue_link_credential, scope, input})

    record = Ash.get!(LinkCredential, id, domain: Domain, authorize?: false)
    [_, encoded] = String.split(token, ".", parts: 2)
    assert record.digest == :crypto.hash(:sha256, Base.url_decode64!(encoded, padding: false))

    record
    |> Ash.Changeset.for_update(:revoke, %{})
    |> Ash.Changeset.force_change_attribute(:expires_at, DateTime.add(DateTime.utc_now(), -1))
    |> Ash.update!(domain: Domain, authorize?: false)

    assert {:error, :unauthorized} = Link.authentication({:external_context, token, "link"})
  end
end
