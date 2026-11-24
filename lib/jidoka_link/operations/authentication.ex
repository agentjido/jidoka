defmodule JidokaLink.Operations.Authentication do
  @moduledoc false

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, User}
  alias Jidoka.Authentication
  alias JidokaLink.ExternalAccess

  @agent_operations ~w(agents.get agents.create agents.revise)
  @chat_installation_operations ~w(chat.rooms.create chat.rooms.list)
  @chat_room_operations ~w(chat.rooms.get chat.rooms.add_agent chat.search chat.message.get chat.thread.reply_status chat.post chat.history subscriptions.subscribe)
  @chat_agent_operations ~w(chat.rooms.open_dm chat.start chat.prompt chat.turn chat.cancel)
  @chat_operations @chat_installation_operations ++
                     @chat_room_operations ++ @chat_agent_operations

  def operations do
    [
      local: [
        auth_routes_prefix: 0,
        sign_in_path: 0,
        sign_out_path: 0,
        register_path: 0,
        password_registration?: 0,
        local_device?: 0,
        scope: 1,
        external_context: 1,
        agent_context: 2,
        chat_context: 3,
        chat_catalog_context: 2,
        password_form: 1,
        claim_local_owner: 3,
        sign_in_local_owner: 1
      ]
    ]
  end

  def local(:auth_routes_prefix), do: Authentication.auth_routes_prefix()
  def local(:sign_in_path), do: Authentication.sign_in_path()
  def local(:sign_out_path), do: Authentication.sign_out_path()
  def local(:register_path), do: Authentication.register_path()
  def local(:password_registration?), do: Authentication.password_registration?()
  def local(:local_device?), do: Authentication.local_device_authentication?()
  def local({:scope, %User{} = user}), do: Scope.for_user(user)
  def local({:scope, _user}), do: nil
  def local({:external_context, token}), do: ExternalAccess.context(token)

  def local({:agent_context, %Scope{user: %User{id: user_id, node_owner: true}}, agent_id})
      when is_binary(agent_id) do
    {:ok,
     %{
       principal: {:human, user_id},
       grants: MapSet.new(@agent_operations, &{&1, agent_id})
     }}
  end

  def local({:agent_context, _scope, _agent_id}), do: {:error, :forbidden}

  def local(
        {:chat_context, %Scope{user: %User{id: user_id, node_owner: true}}, operation, target}
      )
      when operation in @chat_operations and (target == :self or is_binary(target)) do
    target_id = if target == :self, do: user_id, else: target
    {:ok, %{principal: {:human, user_id}, grants: MapSet.new([{operation, target_id}])}}
  end

  def local({:chat_context, _scope, _operation, _target}), do: {:error, :forbidden}

  def local({:chat_catalog_context, %Scope{user: %User{id: user_id, node_owner: true}}, room_id}) do
    principal = {:human, user_id}

    with {:ok, room} <- Jidoka.get_chat_room(principal, room_id) do
      room_grants = Enum.map(@chat_room_operations, &{&1, room_id})
      installation_grants = Enum.map(@chat_installation_operations, &{&1, user_id})

      agent_grants =
        for agent <- room.agents,
            operation <- @chat_agent_operations ++ @agent_operations,
            do: {operation, agent.agent_id}

      {:ok,
       %{
         principal: principal,
         grants: MapSet.new(installation_grants ++ room_grants ++ agent_grants)
       }}
    end
  end

  def local({:chat_catalog_context, _scope, _room_id}), do: {:error, :forbidden}

  def local({:password_form, action}) when action in [:sign_in, :register] do
    strategy = AshAuthentication.Info.strategy!(User, Authentication.strategy())
    {path, ^action} = List.keyfind(AshAuthentication.Strategy.routes(strategy), action, 1)

    %{
      path: Authentication.auth_routes_prefix() <> path,
      confirmation?: action == :register and strategy.confirmation_required?
    }
  end

  def local({:claim_local_owner, ip, name, email}) do
    with :ok <- require_local_device(ip),
         {:ok, %User{} = owner} <- Jidoka.claim_local_owner(name, email) do
      put_session_token(owner)
    end
  end

  def local({:sign_in_local_owner, ip}) do
    with :ok <- require_local_device(ip),
         {:ok, %User{} = owner} <- Accounts.owner() do
      put_session_token(owner)
    end
  end

  defp require_local_device(ip) do
    if Application.fetch_env!(:jidoka, :authentication).profile == :desktop and loopback?(ip),
      do: :ok,
      else: {:error, :local_device_required}
  end

  defp loopback?({127, _b, _c, _d}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?(_ip), do: false

  defp put_session_token(%User{} = owner) do
    case AshAuthentication.Jwt.token_for_user(owner) do
      {:ok, token, _claims} -> {:ok, Ash.Resource.put_metadata(owner, :token, token)}
      :error -> {:error, :session_token_failed}
    end
  end
end
