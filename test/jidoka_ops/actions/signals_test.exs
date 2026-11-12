defmodule JidokaOps.Actions.SignalsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Agents
  alias JidokaOps.Actions.Signals.{Claim, Send}
  alias JidokaTest.AgentDocuments

  test "one Agent sends a trusted Signal and the target Agent claims it" do
    sender_id = unique_id("sender")
    target_id = unique_id("target")
    assert {:ok, _sender} = Agents.create(AgentDocuments.greeter(sender_id, "Sender"))
    assert {:ok, _target} = Agents.create(AgentDocuments.greeter(target_id, "Target"))

    assert {:ok, params} =
             Send.validate_params(%{
               target_agent_id: target_id,
               type: "work.requested",
               subject: "work/42",
               data: %{"task" => "Review"}
             })

    assert {:ok,
            %{
              item_id: item_id,
              signal_id: signal_id,
              status: "created",
              target_agent_id: ^target_id
            } = sent} = Send.run(params, %{agent_id: sender_id})

    assert {:ok, ^sent} = Send.validate_output(sent)
    assert is_binary(item_id)
    assert is_binary(signal_id)

    assert {:ok, claim_params} = Claim.validate_params(%{})

    assert {:ok,
            %{
              claim_id: claim_id,
              item_id: ^item_id,
              signal: signal,
              status: "claimed"
            } = claimed} = Claim.run(claim_params, %{agent_id: target_id})

    assert {:ok, ^claimed} = Claim.validate_output(claimed)
    assert is_binary(claim_id)
    assert signal["id"] == signal_id
    assert signal["source"] == "jidoka://agents/#{sender_id}"
    assert signal["subject"] == "work/42"
    assert signal["type"] == "work.requested"
    assert signal["data"] == %{"task" => "Review"}

    assert {:ok, %{status: "busy"}} = Claim.run(claim_params, %{agent_id: target_id})
  end

  test "Actions require trusted Agent execution context" do
    assert {:ok, send_params} =
             Send.validate_params(%{
               target_agent_id: "target",
               type: "work.requested",
               data: %{}
             })

    assert {:error, :invalid_principal} = Send.run(send_params, %{})
    assert {:error, :invalid_principal} = Claim.run(%{}, %{agent_id: ""})
  end

  test "Agent operations are not available on the MCP surface" do
    assert {:ok, principal} = JidokaOps.Principal.agent(%{agent_id: "agent"})

    assert {:error, :operation_not_allowed} =
             JidokaOps.invoke(
               principal,
               "jidoka/ops/signals/send",
               %{target_agent_id: "target", type: "work.requested", data: %{}},
               :mcp
             )
  end

  defp unique_id(label), do: "#{label}-#{System.unique_integer([:positive])}"
end
