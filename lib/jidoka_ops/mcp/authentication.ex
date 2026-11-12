defmodule JidokaOps.MCP.Authentication do
  @moduledoc """
  Issues and verifies bearer tokens for the user-scoped MCP boundary.

  MCP tokens are signed AshAuthentication user tokens. Their records must
  remain in the shared token store. Each token carries the current MCP grant
  and the compile-selected Jidoka authentication profile.
  """

  alias AshAuthentication.{Jwt, TokenResource}
  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, Token, User}

  @api "mcp"
  @scope "mcp:catalog:read"

  @type auth_error :: :invalid_principal | :invalid_token | :setup_required | :token_issue_failed

  @doc "Returns the scope required by the read-only MCP endpoint."
  @spec scope() :: String.t()
  def scope, do: @scope

  @doc "Issues a stored, revocable MCP bearer token for the owner user."
  @spec issue_token(User.t()) :: {:ok, String.t()} | {:error, auth_error()}
  def issue_token(%User{} = user) do
    if Accounts.owner?(user), do: issue_owner_token(user), else: {:error, :invalid_principal}
  end

  def issue_token(_user), do: {:error, :invalid_principal}

  defp issue_owner_token(user) do
    case Jidoka.Onboarding.access(:mcp, user) do
      :allow ->
        claims = %{
          "jidoka_api" => @api,
          "jidoka_profile" => profile(),
          "purpose" => "user",
          "scope" => @scope
        }

        case Jwt.token_for_user(user, claims, purpose: :user) do
          {:ok, token, _claims} -> {:ok, token}
          :error -> {:error, :token_issue_failed}
        end

      {:deny, _reason} ->
        {:error, :setup_required}
    end
  end

  @doc "Authenticates one MCP bearer token and returns its Jidoka request scope."
  @spec authenticate(String.t()) ::
          {:ok, Scope.t()} | {:error, :invalid_token | :setup_required}
  def authenticate(token) when is_binary(token) and byte_size(token) > 0 do
    with {:ok, claims, User} <- Jwt.verify(token, :jidoka),
         :ok <- validate_claims(claims),
         :ok <- stored_token(claims),
         {:ok, %User{} = user} <-
           AshAuthentication.subject_to_user(claims["sub"], User),
         :allow <- Jidoka.Onboarding.access(:mcp, user),
         {:ok, scope} <- authorize(user) do
      {:ok, scope}
    else
      {:deny, :setup_required} -> {:error, :setup_required}
      _error -> {:error, :invalid_token}
    end
  end

  def authenticate(_token), do: {:error, :invalid_token}

  @doc "Revokes one valid MCP bearer token."
  @spec revoke_token(String.t()) :: :ok | {:error, :invalid_token | :setup_required}
  def revoke_token(token) do
    with {:ok, _scope} <- authenticate(token),
         :ok <- TokenResource.revoke(Token, token) do
      :ok
    else
      {:error, :setup_required} -> {:error, :setup_required}
      _error -> {:error, :invalid_token}
    end
  end

  defp validate_claims(%{
         "jidoka_api" => @api,
         "jidoka_profile" => profile,
         "jti" => jti,
         "purpose" => "user",
         "scope" => @scope,
         "sub" => subject
       })
       when is_binary(jti) and is_binary(subject) do
    if profile == profile(), do: :ok, else: {:error, :wrong_profile}
  end

  defp validate_claims(_claims), do: {:error, :invalid_claims}

  defp stored_token(%{"jti" => jti, "sub" => subject}) do
    case AshAuthentication.TokenResource.Actions.get_token(
           Token,
           %{"jti" => jti, "purpose" => "user"}
         ) do
      {:ok, [%Token{subject: ^subject}]} -> :ok
      _missing_or_mismatched -> {:error, :invalid_token_record}
    end
  end

  defp authorize(%User{} = user) do
    if Accounts.owner?(user),
      do: {:ok, Scope.for_user(user)},
      else: {:error, :unauthorized_principal}
  end

  defp profile, do: Jidoka.Authentication.profile() |> Atom.to_string()
end
