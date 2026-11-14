defmodule Jidoka.Ingress.Store do
  @moduledoc """
  Closed Ash persistence boundary for Agent Ingress inboxes.

  Queue state, credentials, transactions, and public value mapping are kept in
  private modules under this namespace. Callers use this module so the storage
  implementation does not become part of the context API.
  """

  alias Jidoka.Ingress.Store.{Credentials, Queue}

  @doc false
  defdelegate ensure_inbox(agent_id), to: Queue

  @doc false
  defdelegate put(agent_id, envelope), to: Queue

  @doc false
  defdelegate get_inbox(agent_id), to: Queue

  @doc false
  defdelegate list_items(agent_id, opts), to: Queue

  @doc false
  defdelegate get_item(item_id), to: Queue

  @doc false
  defdelegate set_status(agent_id, status), to: Queue

  @doc false
  defdelegate destroy(agent_id), to: Queue

  @doc false
  defdelegate prepare_deletion(agent_id), to: Queue

  @doc false
  defdelegate retry(item_id), to: Queue

  @doc false
  defdelegate discard(item_id), to: Queue

  @doc false
  defdelegate claim_next(agent_id, opts \\ []), to: Queue

  @doc false
  defdelegate pending_agent_ids(now, limit), to: Queue

  @doc false
  defdelegate pending?(), to: Queue

  @doc false
  defdelegate complete(claim_id), to: Queue

  @doc false
  defdelegate defer(claim_id, reason, details, delay_ms), to: Queue

  @doc false
  defdelegate fail(claim_id, reason, details, opts \\ []), to: Queue

  @doc false
  defdelegate rotate_token(agent_id), to: Credentials

  @doc false
  defdelegate authenticate(agent_id, token), to: Credentials

  @doc false
  defdelegate list_lifecycle(item_id), to: Queue
end
