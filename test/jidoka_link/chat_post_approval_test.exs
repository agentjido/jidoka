defmodule JidokaLinkTest.ChatPostApprovalTest do
  use Jidoka.StorageCase, async: false

  setup do
    owner = create_test_owner!()
    principal = {:human, owner.id}
    scope = JidokaLink.authentication({:scope, owner})
    {:ok, room} = JidokaLink.chat({:create_group, principal, "Approval pilot"})
    {:ok, other} = JidokaLink.chat({:create_group, principal, "Other room"})

    assert {:ok, credential} =
             JidokaLink.authentication(
               {:issue_link_credential, scope,
                %{
                  "transport" => "link",
                  "label" => "Approval pilot",
                  "grants" => %{"chat.post.approved" => [room.id, other.id]}
                }}
             )

    input = %{"room_id" => room.id, "text" => "Approved fixture", "retry_key" => "post-1"}
    %{scope: scope, principal: principal, credential: credential, input: input, other: other.id}
  end

  test "binds the approval to validated input, target and a live credential", context do
    %{scope: scope, credential: %{token: token, id: id}, input: input, other: other} = context

    assert {:error, :invalid_input} =
             JidokaLink.approve_chat_post(scope, token, Map.delete(input, "retry_key"))

    assert {:error, :approval_required} = JidokaLink.post_approved_chat(token, input, nil)

    assert {:ok, access} = JidokaLink.authentication({:external_context, token, "link"})

    assert {:error, %{"code" => "forbidden"}} =
             JidokaLink.chat(access, {:post, input["room_id"], input["text"], input["retry_key"]})

    assert {:ok, approval} = JidokaLink.approve_chat_post(scope, token, input)

    for modified <- [
          %{input | "room_id" => other},
          %{input | "text" => "Changed fixture"},
          %{input | "retry_key" => "another-delivery"}
        ] do
      assert {:error, %{"code" => "approval_mismatch"}} =
               JidokaLink.post_approved_chat(token, modified, approval)
    end

    assert :ok = JidokaLink.authentication({:revoke_link_credential, scope, id})
    assert {:error, :unauthorized} = JidokaLink.post_approved_chat(token, input, approval)

    for room <- [input["room_id"], other] do
      assert {:ok, %{messages: []}} =
               JidokaLink.chat({:history, context.principal, room, {:timeline, []}})
    end
  end

  test "replays a committed write after its worker dies before returning the result", context do
    %{scope: scope, credential: %{token: token}, input: input, principal: principal} = context
    assert {:ok, approval} = JidokaLink.approve_chat_post(scope, token, input)

    worker =
      start_supervised!(
        {Task,
         fn ->
           receive do
             :dispatch ->
               {:ok, %{"message_id" => _id}} =
                 JidokaLink.post_approved_chat(token, input, approval)

               Process.exit(self(), :kill)
           end
         end},
        restart: :temporary
      )

    monitor = Process.monitor(worker)
    send(worker, :dispatch)
    assert_receive {:DOWN, ^monitor, :process, ^worker, :killed}, 5_000

    assert {:ok, %{messages: [%{id: id}]}} =
             JidokaLink.chat({:history, principal, input["room_id"], {:timeline, []}})

    assert {:ok, %{"message_id" => ^id}} = JidokaLink.post_approved_chat(token, input, approval)

    assert {:ok, %{messages: [%{id: ^id, text: "Approved fixture"}]}} =
             JidokaLink.chat({:history, principal, input["room_id"], {:timeline, []}})
  end
end
