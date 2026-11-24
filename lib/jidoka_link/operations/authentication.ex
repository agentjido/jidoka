defmodule JidokaLink.Operations.Authentication do
  @moduledoc false

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, User}
  alias Jidoka.{Authentication, Onboarding}
  alias JidokaLink.ExternalAccess

  @agent_operations ~w(agents.get agents.create agents.revise)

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
         {:ok, %{owner: %User{} = owner}} <- Onboarding.claim_local_owner(name, email) do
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
