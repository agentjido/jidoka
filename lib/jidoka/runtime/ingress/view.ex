defmodule Jidoka.Runtime.Ingress.View do
  @moduledoc false

  def inbox(inbox) do
    %{
      agent_id: inbox.agent_id,
      id: inbox.agent_id,
      address: "jidoka://agents/#{inbox.agent_id}/ingress",
      status: inbox.status,
      current_item_id: inbox.current_item_id,
      lease_expires_at: inbox.lease_expires_at,
      last_received_at: inbox.last_received_at,
      last_delivered_at: inbox.last_delivered_at,
      inserted_at: inbox.inserted_at,
      updated_at: inbox.updated_at
    }
  end

  def item(item, include_envelope?) when is_boolean(include_envelope?) do
    value = %{
      id: item.id,
      agent_id: item.agent_id,
      signal_id: item.signal_id,
      signal_source: item.signal_source,
      signal_type: item.signal_type,
      signal_subject: item.signal_subject,
      state: item.state,
      attempt_count: item.attempt_count,
      available_at: item.available_at,
      claim_id: item.claim_id,
      claimed_until: item.claimed_until,
      failure_code: item.failure_code,
      failure_details: item.failure_details,
      received_at: item.received_at,
      completed_at: item.completed_at,
      inserted_at: item.inserted_at,
      updated_at: item.updated_at
    }

    if include_envelope?, do: Map.put(value, :envelope, item.envelope), else: value
  end
end
