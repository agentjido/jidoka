defmodule JidokaWeb.LinkCredentialTest do
  use Jidoka.StorageCase, async: false

  @behaviour JidokaWeb.HostAuth

  alias JidokaLink, as: Link
  alias Jidoka.Accounts.{Domain, LinkCredential}
  alias JidokaWeb.HostAuth
  alias Phoenix.LiveView.{Lifecycle, Socket}

  test "host authentication checks the binding on each request and LiveView event" do
    assert {:ok, binding_id} = Jidoka.bind_host_owner("host", "owner-1", "owner@host.test")

    conn = Plug.Test.conn(:get, "/jidoka")
    assert %{status: 403, halted: true} = HostAuth.call(conn, HostAuth.init(__MODULE__))
    conn = Plug.Conn.assign(conn, :host_account, "owner-1")

    assert %{assigns: %{jidoka_user: %{node_owner: true}, jidoka_binding_id: ^binding_id}} =
             HostAuth.call(conn, __MODULE__)

    view_session = %{
      "jidoka_host_session" => session(conn),
      "jidoka_prefix" => "/jidoka"
    }

    socket = %Socket{private: %{lifecycle: Lifecycle.build([])}}
    assert {:cont, mounted} = HostAuth.on_mount(__MODULE__, %{}, view_session, socket)
    assert HostAuth.live_owner?(mounted.assigns)
    assert {:cont, ^mounted} = Lifecycle.handle_event("change", %{}, mounted)

    assert :ok = Jidoka.revoke_host_owner("host", "owner-1")
    refute HostAuth.live_owner?(mounted.assigns)

    assert {:halt, %{redirected: {:redirect, %{to: "/jidoka"}}}} =
             Lifecycle.handle_event("change", %{}, mounted)

    assert {:halt, %{redirected: {:redirect, %{to: "/jidoka"}}}} =
             HostAuth.on_mount(__MODULE__, %{}, view_session, %Socket{})
  end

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

  @impl true
  def from_conn(conn), do: conn |> session() |> from_session()

  @impl true
  def session(conn), do: %{"account" => conn.assigns[:host_account]}

  @impl true
  def from_session(%{"account" => account}) when is_binary(account), do: {:ok, "host", account}
  def from_session(_session), do: :error
end
