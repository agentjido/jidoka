defmodule Jidoka.Runtime.Sessions.StoreTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Runtime.Sessions.{Domain, Message, Session}

  @opts [domain: Domain, action: :create, authorize?: false]

  test "reads legacy Sessions and Messages without adopting their old binding" do
    id = "session_legacy"
    agent_id = "old-agent"

    Ash.create!(
      Session,
      %{
        id: id,
        agent_id: agent_id,
        title: "Old conversation",
        agent_definition_version: 1,
        agent_stream_version: 3
      },
      @opts
    )

    for {position, role, text} <- [{1, :assistant, "Old answer"}, {0, :user, "Old question"}] do
      Ash.create!(
        Message,
        %{
          id: "#{id}-#{position}",
          session_id: id,
          position: position,
          role: role,
          payload: %{"content" => text},
          request_id: "legacy-request",
          run_id: "legacy-run",
          status: :completed,
          occurred_at_ms: position + 1
        },
        @opts
      )
    end

    assert {:ok, %{revision: nil, messages: [question, answer]}} = Jidoka.get_session(id)
    assert question.payload["content"] == "Old question"
    assert answer.payload["content"] == "Old answer"
    assert {:ok, [%{id: ^id, revision: nil} = summary]} = Jidoka.list_session_summaries(agent_id)
    refute Map.has_key?(summary, :messages)

    assert {:error, :session_definition_changed} =
             Jidoka.send_message(id, "Continue", idempotency_key: "new")

    assert {:ok, %{status: :closed, messages: [^question, ^answer]} = closed} =
             Jidoka.close_session(id)

    assert {:ok, ^closed} = Jidoka.close_session(id)
  end
end
