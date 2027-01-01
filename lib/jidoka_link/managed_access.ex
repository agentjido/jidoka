defmodule JidokaLink.ManagedAccess do
  @moduledoc false

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, User}
  alias JidokaLink.Catalog

  @mcp_grants ~w(agents.get agents.create agents.revise)
  @a2a_grants ~w(chat.start chat.prompt chat.turn chat.cancel)
  @max_grants 100

  @doc "Parses grants for a managed Link credential."
  def grants("mcp"), do: @mcp_grants
  def grants("a2a"), do: @a2a_grants
  def grants("link"), do: Catalog.grant_ids()
  def grants(_transport), do: []

  @doc "Issues a transport-specific Link credential."
  def issue(%Scope{user: %User{id: owner_id, node_owner: true}, binding_id: binding_id}, %{
        "label" => label,
        "transport" => transport,
        "grants" => requested
      })
      when is_binary(label) and is_map(requested) do
    principal = {:human, owner_id}

    with label when byte_size(label) in 1..100 <- String.trim(label),
         {:ok, grants} <- validate_grants(requested, transport, principal) do
      Accounts.issue_link_credential(owner_id, binding_id, label, transport, grants)
    else
      _other -> {:error, :invalid_credential}
    end
  end

  def issue(_scope, _input), do: {:error, :invalid_credential}

  @doc "Lists the Link credentials visible in the given scope."
  def list(%Scope{user: %User{id: owner_id, node_owner: true}, binding_id: binding_id}),
    do: Accounts.list_link_credentials(owner_id, binding_id)

  def list(_scope), do: {:error, :unauthorized}

  @doc "Revokes a Link credential from the given scope."
  def revoke(%Scope{user: %User{id: owner_id, node_owner: true}, binding_id: binding_id}, id),
    do: Accounts.revoke_link_credential(owner_id, binding_id, id)

  def revoke(_scope, _id), do: {:error, :unauthorized}

  @doc "Resolves a managed Link bearer token to its connection context."
  def context(token, transport) do
    with {:ok, credential} <- Accounts.authenticate_link_credential(token, transport) do
      {:ok, credential_context(credential)}
    end
  end

  @doc false
  def inspect_credentials do
    with {:ok, %{id: owner}} <- Accounts.owner(),
         {:ok, records} <- Accounts.list_link_credentials(owner, nil) do
      {:ok,
       for credential <- records, credential.transport == "link" do
         credential
         |> Map.take([:id, :label, :expires_at])
         |> Map.put(:state, credential_state(credential))
       end}
    else
      {:ok, nil} -> {:ok, []}
      {:error, _reason} = error -> error
    end
  end

  @doc false
  def inspect_grant(id, operation, target) do
    with true <- operation in grants("link") || {:error, :unknown_operation},
         {:ok, %{id: owner}} <- Accounts.owner(),
         {:ok, records} <- Accounts.list_link_credentials(owner, nil),
         %{transport: "link"} = credential <- Enum.find(records, &(&1.id == id)),
         :active <- credential_state(credential) do
      case Catalog.inspect_grant(operation, target, credential_context(credential)) do
        {:ok, actual} -> {:ok, %{allowed?: true, reason: :grant_matches, target: actual}}
        {{:error, reason}, actual} -> {:ok, %{allowed?: false, reason: reason, target: actual}}
        {:error, _reason} = error -> error
      end
    else
      nil -> {:error, :credential_not_found}
      {:ok, nil} -> {:error, :credential_not_found}
      {:error, _reason} = error -> error
      state when is_atom(state) -> {:ok, %{allowed?: false, reason: state, target: nil}}
      _other -> {:error, :credential_not_found}
    end
  end

  defp credential_context(credential) do
    grants =
      for {operation, targets} <- credential.grants,
          target <- targets,
          into: MapSet.new(),
          do: {operation, target}

    %{
      principal: {:human, credential.owner_id},
      grants: grants,
      credential_id: credential.id,
      binding_id: credential.binding_id,
      expires_at: credential.expires_at
    }
  end

  defp credential_state(credential) do
    cond do
      credential.revoked_at -> :revoked
      DateTime.compare(credential.expires_at, DateTime.utc_now()) != :gt -> :expired
      active?(%{credential_id: credential.id}) -> :active
      true -> :binding_or_owner_inactive
    end
  end

  @doc "Checks whether a managed Link credential is still active."
  def active?(%{credential_id: id}), do: Accounts.link_credential_active?(id)
  def active?(_context), do: true

  @doc "Subscribes the calling process to credential revocation."
  def watch(%{credential_id: id, binding_id: binding_id}) do
    :ok = Phoenix.PubSub.subscribe(Jidoka.PubSub, "link-credential:" <> id)

    if binding_id, do: watch_binding(binding_id), else: :ok
  end

  def watch(_context), do: :ok

  @doc "Subscribes the calling process to binding revocation."
  def watch_binding(id), do: Phoenix.PubSub.subscribe(Jidoka.PubSub, "identity-binding:" <> id)

  defp validate_grants(requested, transport, principal)
       when map_size(requested) in 1..@max_grants do
    allowed = grants(transport)

    Enum.reduce_while(requested, {:ok, %{}, 0}, fn {operation, targets}, {:ok, grants, count} ->
      with true <- operation in allowed,
           true <- is_list(targets) and length(targets) in 1..@max_grants,
           true <- count + length(targets) <= @max_grants,
           {:ok, targets} <- validate_targets(operation, targets, principal) do
        {:cont, {:ok, Map.put(grants, operation, targets), count + length(targets)}}
      else
        _other -> {:halt, {:error, :invalid_grant}}
      end
    end)
    |> case do
      {:ok, grants, _count} -> {:ok, grants}
      {:error, _reason} = error -> error
    end
  end

  defp validate_grants(_requested, _transport, _principal), do: {:error, :invalid_grant}

  defp validate_targets(operation, targets, principal) do
    target_kind = Catalog.grant_target(operation)

    if Enum.all?(targets, &valid_target?(&1, target_kind, operation, principal)) do
      {:ok, Enum.uniq(targets)}
    else
      {:error, :invalid_grant}
    end
  end

  defp valid_target?(target, :principal, _operation, {:human, owner_id}),
    do: target == owner_id

  defp valid_target?(target, "room_id", _operation, principal) when is_binary(target),
    do: match?({:ok, _room}, Jidoka.get_chat_room(principal, target))

  defp valid_target?(target, "target", "subscriptions.subscribe", principal)
       when is_binary(target),
       do: match?({:ok, _room}, Jidoka.get_chat_room(principal, target))

  defp valid_target?(target, "id", "agents.create", _principal) when is_binary(target),
    do: byte_size(target) in 1..64 and target != "*" and target == String.trim(target)

  # Work can be granted on an Agent instance as well as on an Agent.
  defp valid_target?("instance:" <> _key = target, target_kind, "work." <> _name, _principal)
       when target_kind in ["agent_id", "target"],
       do: match?({:ok, _status}, Jidoka.agent_runtime_status(target))

  defp valid_target?(target, target_kind, _operation, _principal)
       when target_kind in ["id", "agent_id", "target"] and is_binary(target),
       do: match?({:ok, _agent}, Jidoka.get_agent_definition(target))

  defp valid_target?(_target, _target_kind, _operation, _principal), do: false
end
