defmodule Jidoka.ChatWriteTraceTest do
  use Jidoka.StorageCase, async: false

  setup do
    {:ok, owner} = JidokaTest.OwnerFixtures.register_incomplete_user()

    assert {:ok, %{agent_id: "operator"}} =
             Jidoka.finish_onboarding(owner, "Operator", "openai:gpt-4o-mini",
               probe: fn _ -> :ok end
             )

    %{owner: owner}
  end

  test "keeps the approved write receipt across a worker crash and distinguishes the replay", %{
    owner: owner
  } do
    principal = {:human, owner.id}
    scope = JidokaLink.authentication({:scope, owner})
    assert {:ok, %{id: source}} = Jidoka.start_chat_conversation(principal, "operator")

    assert {:ok, turn} =
             Jidoka.prompt_chat(principal, source, "operator", "Trace a write.", "source")

    assert {:ok, %{id: target}} = JidokaLink.chat({:create_group, principal, "Trace test"})

    assert {:ok, %{token: token}} =
             JidokaLink.authentication(
               {:issue_link_credential, scope,
                %{
                  "transport" => "link",
                  "label" => "Trace fixture",
                  "grants" => %{"chat.post.approved" => [target]}
                }}
             )

    input = %{"room_id" => target, "text" => "Approved fixture", "retry_key" => "fixture-write"}
    assert {:ok, approval} = JidokaLink.approve_chat_post(scope, token, input)
    trace = %{turn_id: turn, jido_tool_call_id: "initial-call"}

    worker =
      start_supervised!(
        {Task,
         fn ->
           receive do
             :dispatch ->
               {:ok, _result} = JidokaLink.post_approved_chat(token, input, approval, trace)
               Process.exit(self(), :kill)
           end
         end},
        restart: :temporary
      )

    monitor = Process.monitor(worker)
    send(worker, :dispatch)
    assert_receive {:DOWN, ^monitor, :process, ^worker, :killed}, 5_000

    assert {:ok, [%{stage: "link_write", details: committed}]} = Jidoka.Chat.turn_events(turn)

    assert %{
             message_id: id,
             status: "committed",
             approval_id: approval_id,
             call_id: "initial-call"
           } =
             committed

    assert {:ok, %{messages: [%{id: ^id, text: "Approved fixture"}]}} =
             JidokaLink.chat({:history, principal, target, {:timeline, []}})

    retry = %{trace | jido_tool_call_id: "retry-call"}

    assert {:ok, %{"message_id" => ^id}} =
             JidokaLink.post_approved_chat(token, input, approval, retry)

    assert {:ok, [_, %{stage: "link_write", details: replayed}]} = Jidoka.Chat.turn_events(turn)

    assert %{
             message_id: ^id,
             status: "replayed",
             approval_id: ^approval_id,
             call_id: "retry-call"
           } =
             replayed

    assert replayed.retry_key_digest == committed.retry_key_digest
    assert replayed.link_request_id != committed.link_request_id

    assert {:ok, %{messages: [%{id: ^id, text: "Approved fixture"}]}} =
             JidokaLink.chat({:history, principal, target, {:timeline, []}})
  end
end
