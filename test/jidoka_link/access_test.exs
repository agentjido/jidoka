defmodule JidokaLinkTest.AccessTest do
  use ExUnit.Case, async: false

  import Mimic, only: [verify_on_exit!: 1]

  alias JidokaLink.BrowserAuth

  @moduletag :unit
  @owner "owner-fixture"
  @principal {:human, @owner}
  @binding "binding-fixture"
  @credential "01234567-8901-2345-6789-012345678901"
  @token "jlk_" <> @credential <> "." <> String.duplicate("s", 43)
  @room "room_fixture"

  setup :verify_on_exit!

  setup do
    Mimic.copy(Jidoka)
    Mimic.copy(Jidoka.Accounts)
    resource = BrowserAuth.user_resource()
    owner = struct(resource, id: @owner, node_owner: true)
    scope = %{auth({:scope, owner}) | binding_id: @binding}
    %{scope: scope}
  end

  test "requires an owner scope and passes exact normalized targets and host binding to storage",
       %{scope: scope} do
    for operation <- ["chat.post", "subscriptions.subscribe"] do
      assert operation in auth({:link_grants, "link"})
      refute operation in auth({:link_grants, "mcp"})
    end

    assert auth({:link_grants, "mcp"}) == ~w(agents.get agents.create agents.revise)
    assert auth({:link_grants, "a2a"}) == ~w(chat.start chat.prompt chat.turn chat.cancel)
    assert auth({:link_grants, "unknown"}) == []

    Mimic.stub(Jidoka, :get_chat_room, fn @principal, @room -> {:ok, %{}} end)
    Mimic.expect(Jidoka, :get_agent_definition, fn "saved-agent" -> {:ok, %{}} end)

    grants = %{
      "chat.post" => [@room, @room],
      "subscriptions.subscribe" => [@room],
      "agents.create" => ["new-agent"],
      "chat.start" => ["saved-agent"],
      "system.inventory" => [@owner]
    }

    normalized = Map.put(grants, "chat.post", [@room])

    Mimic.expect(Jidoka.Accounts, :issue_link_credential, fn @owner,
                                                             @binding,
                                                             "Automation",
                                                             "link",
                                                             ^normalized ->
      {:ok, %{id: @credential}}
    end)

    assert {:error, :invalid_credential} = issue(nil, "link", grants)
    assert {:ok, %{id: @credential}} = issue(scope, "link", grants, " Automation ")
  end

  test "rejects invalid grants before issuing a credential", %{scope: scope} do
    Mimic.reject(Jidoka.Accounts, :issue_link_credential, 5)
    Mimic.expect(Jidoka, :get_agent_definition, fn "missing" -> {:error, :agent_not_found} end)
    Mimic.expect(Jidoka, :get_chat_room, fn @principal, "hidden" -> {:error, :room_not_found} end)

    for {transport, grants} <- [
          {"link", %{}},
          {"mcp", %{"chat.start" => ["desk"]}},
          {"link", %{"agents.create" => ["*"]}},
          {"link", %{"agents.create" => [" untrimmed"]}},
          {"link", %{"agents.create" => [nil]}},
          {"link", %{"agents.get" => "desk"}},
          {"link", %{"agents.get" => []}},
          {"link", %{"agents.get" => ["missing"]}},
          {"link", %{"chat.post" => ["hidden"]}},
          {"link", %{"system.inventory" => ["other-owner"]}},
          {"link", %{"agents.create" => List.duplicate("desk", 101)}},
          {"link",
           %{
             "agents.create" => for(id <- 1..100, do: "desk-#{id}"),
             "system.inventory" => [@owner]
           }}
        ] do
      assert {:error, :invalid_credential} = issue(scope, transport, grants)
    end

    assert {:error, :invalid_credential} =
             issue(scope, "link", %{"agents.create" => ["desk"]}, " ")
  end

  test "resolves credentials for a transport and uses the owner binding for list and revoke", %{
    scope: scope
  } do
    record = credential()
    expires_at = record.expires_at

    Mimic.expect(Jidoka.Accounts, :authenticate_link_credential, fn @token, "link" ->
      {:ok, record}
    end)

    Mimic.expect(Jidoka.Accounts, :authenticate_link_credential, fn @token, "mcp" ->
      {:error, :unauthorized}
    end)

    Mimic.expect(Jidoka.Accounts, :list_link_credentials, fn @owner, @binding ->
      {:ok, [record]}
    end)

    Mimic.expect(Jidoka.Accounts, :revoke_link_credential, fn @owner, @binding, @credential ->
      :ok
    end)

    Mimic.expect(Jidoka.Accounts, :link_credential_active?, fn @credential -> false end)

    assert {:ok,
            %{
              principal: @principal,
              credential_id: @credential,
              binding_id: @binding,
              expires_at: ^expires_at,
              grants: grants
            } = context} = auth({:external_context, @token, "link"})

    assert grants ==
             MapSet.new([
               {"chat.post.approved", @room},
               {"system.inventory", @owner},
               {"subscriptions.subscribe", @room}
             ])

    assert {:error, :unauthorized} = auth({:external_context, @token, "mcp"})

    assert {:error, :unauthorized} = auth({:list_link_credentials, nil})
    assert {:error, :unauthorized} = auth({:revoke_link_credential, nil, @credential})
    assert {:ok, [^record]} = auth({:list_link_credentials, scope})
    assert :ok = auth({:revoke_link_credential, scope, @credential})
    refute JidokaLink.credential_active?(context)
  end

  test "inspects current grants and redacts credential fields from the inventory" do
    record = credential()
    other_transport = %{record | id: "mcp", transport: "mcp"}
    expired = %{record | id: "expired", expires_at: ~U[2020-01-01 00:00:00Z]}
    revoked = %{record | id: "revoked", revoked_at: DateTime.utc_now()}
    inactive = %{record | id: "inactive"}

    Mimic.stub(Jidoka.Accounts, :owner, fn -> {:ok, %{id: @owner}} end)

    Mimic.stub(Jidoka.Accounts, :list_link_credentials, fn @owner, nil ->
      {:ok, [record, other_transport, expired, revoked, inactive]}
    end)

    Mimic.stub(Jidoka.Accounts, :link_credential_active?, fn
      @credential -> true
      "inactive" -> false
    end)

    assert {:ok, summaries} = JidokaLink.inspect_managed_credentials()

    assert Enum.map(summaries, &{&1.id, &1.state}) == [
             {@credential, :active},
             {"expired", :expired},
             {"revoked", :revoked},
             {"inactive", :binding_or_owner_inactive}
           ]

    assert Enum.all?(summaries, &(Enum.sort(Map.keys(&1)) == [:expires_at, :id, :label, :state]))

    for {operation, target, actual, allowed, reason} <- [
          {"system.inventory", "ignored", @owner, true, :grant_matches},
          {"subscriptions.subscribe", @room, @room, true, :grant_matches},
          {"chat.post.approved", @room, @room, true, :grant_matches},
          {"agents.create", "another", "another", false, :forbidden},
          {"chat.post.approved", "", "", false, :invalid_input}
        ] do
      assert {:ok, %{target: ^actual, allowed?: ^allowed, reason: ^reason}} =
               JidokaLink.inspect_grant(@credential, operation, target)
    end

    assert {:ok, %{allowed?: false, reason: :expired, target: nil}} =
             JidokaLink.inspect_grant("expired", "chat.post.approved", @room)

    assert {:error, :unknown_operation} =
             JidokaLink.inspect_grant(@credential, "not.registered", @room)

    assert {:error, :credential_not_found} = JidokaLink.inspect_grant("mcp", "agents.get", "desk")

    assert {:error, :credential_not_found} =
             JidokaLink.inspect_grant("missing", "agents.get", "desk")

    Mimic.stub(Jidoka.Accounts, :owner, fn -> {:ok, nil} end)
    assert {:ok, []} = JidokaLink.inspect_managed_credentials()

    assert {:error, :credential_not_found} =
             JidokaLink.inspect_grant(@credential, "agents.get", "desk")
  end

  test "browser grants follow the owner, the selected Agent, and membership in the room", %{
    scope: scope
  } do
    Mimic.expect(Jidoka, :get_chat_room, fn @principal, @room ->
      {:ok, %{agents: [%{agent_id: "desk"}]}}
    end)

    Mimic.expect(Jidoka, :get_chat_room, fn @principal, "other" -> {:error, :room_not_found} end)

    assert {:ok, %{principal: @principal, grants: grants}} =
             BrowserAuth.agent_context(scope, "desk")

    assert grants == MapSet.new(~w(agents.get agents.create agents.revise), &{&1, "desk"})

    assert {:ok, %{grants: grants}} = BrowserAuth.chat_context(scope, "chat.rooms.create", :self)
    assert grants == MapSet.new([{"chat.rooms.create", @owner}])

    assert {:ok, %{grants: grants}} = BrowserAuth.chat_context(scope, "chat.post", @room)
    assert grants == MapSet.new([{"chat.post", @room}])

    assert {:ok, %{principal: @principal, grants: grants}} =
             BrowserAuth.chat_catalog_context(scope, @room)

    assert MapSet.subset?(
             MapSet.new([
               {"chat.rooms.list", @owner},
               {"chat.history", @room},
               {"chat.prompt", "desk"}
             ]),
             grants
           )

    refute MapSet.member?(grants, {"chat.prompt", "other-agent"})

    assert {:error, :room_not_found} = BrowserAuth.chat_catalog_context(scope, "other")
    assert {:error, :forbidden} = BrowserAuth.chat_catalog_context(nil, @room)
    assert {:error, :forbidden} = BrowserAuth.agent_context(nil, "desk")
    assert {:error, :forbidden} = BrowserAuth.chat_context(scope, "system.inventory", :self)
  end

  test "approved Chat writes carry the request, approval, and trace IDs to Jidoka", %{
    scope: scope
  } do
    Mimic.stub(Jidoka.Accounts, :authenticate_link_credential, fn @token, "link" ->
      {:ok, credential()}
    end)

    input = %{"room_id" => @room, "text" => "Approved text", "retry_key" => "original-retry"}
    assert {:error, :unauthorized} = JidokaLink.approve_chat_post(nil, @token, input)

    assert {:error, :unauthorized} =
             JidokaLink.approve_chat_post(%{scope | binding_id: nil}, @token, input)

    assert {:error, :invalid_input} =
             JidokaLink.approve_chat_post(scope, @token, Map.delete(input, "retry_key"))

    assert {:error, :forbidden} =
             JidokaLink.approve_chat_post(scope, @token, %{input | "room_id" => "elsewhere"})

    assert {:ok, approval} = JidokaLink.approve_chat_post(scope, @token, input)
    assert {:error, :approval_required} = JidokaLink.post_approved_chat(@token, input, nil)

    trace = %{turn_id: "reply_fixture", jido_tool_call_id: "call-fixture"}

    Mimic.expect(Jidoka, :post_chat_message, fn @principal,
                                                @room,
                                                %{text: "Approved text"},
                                                opts ->
      assert opts[:idempotency_key] == "original-retry"

      assert %{
               target_id: @room,
               status: :committed,
               grant: "chat.post.approved",
               turn_id: "reply_fixture",
               call_id: "call-fixture",
               link_request_id: request_id,
               approval_id: approval_id,
               input_digest: input_digest,
               retry_key_digest: retry_digest
             } = opts[:approved_link_receipt]

      assert request_id != approval_id
      assert byte_size(input_digest) == 64
      assert byte_size(retry_digest) == 64
      {:ok, %{id: "saved-message"}}
    end)

    assert {:ok, %{"room_id" => @room, "message_id" => "saved-message"}} =
             JidokaLink.post_approved_chat(@token, input, approval, trace)

    assert {:error, %{"code" => "approval_mismatch"}} =
             JidokaLink.post_approved_chat(@token, %{input | "text" => "Changed text"}, approval)

    assert {:error, %{"code" => "approval_expired"}} =
             JidokaLink.post_approved_chat(@token, input, %{approval | expires_at: 0})
  end

  test "watches only the credential and host binding associated with the context" do
    Mimic.copy(Phoenix.PubSub)

    Mimic.expect(Phoenix.PubSub, :subscribe, fn :"Elixir.Jidoka.PubSub",
                                                "link-credential:" <> @credential ->
      :ok
    end)

    Mimic.expect(Phoenix.PubSub, :subscribe, 2, fn :"Elixir.Jidoka.PubSub",
                                                   "identity-binding:" <> @binding ->
      :ok
    end)

    assert :ok = JidokaLink.watch_credential(%{credential_id: @credential, binding_id: @binding})
    assert :ok = JidokaLink.watch_host_binding(@binding)
    assert :ok = JidokaLink.watch_credential(%{principal: @principal})
  end

  test "returns failure from credential storage and host owner resolution" do
    Mimic.expect(Jidoka.Accounts, :resolve_host_owner, fn "host", "subject" ->
      {:error, :unauthorized}
    end)

    assert {:error, :unauthorized} = auth({:host_owner, "host", "subject"})

    Mimic.stub(Jidoka.Accounts, :owner, fn -> {:error, :unavailable} end)
    assert {:error, :unavailable} = JidokaLink.inspect_managed_credentials()
    assert {:error, :unavailable} = JidokaLink.inspect_grant(@credential, "agents.get", "desk")
    assert "chat.post.approved" in JidokaLink.inspect_grant_operations()
  end

  defp credential do
    %{
      id: @credential,
      label: "Trial",
      owner_id: @owner,
      binding_id: @binding,
      transport: "link",
      expires_at: DateTime.add(DateTime.utc_now(), 3600),
      revoked_at: nil,
      grants: %{
        "chat.post.approved" => [@room],
        "system.inventory" => [@owner],
        "subscriptions.subscribe" => [@room]
      }
    }
  end

  defp auth(request), do: JidokaLink.authentication(request)

  defp issue(scope, transport, grants, label \\ "Automation") do
    auth(
      {:issue_link_credential, scope,
       %{"label" => label, "transport" => transport, "grants" => grants}}
    )
  end
end
