defmodule Jidoka.Accounts do
  use Boundary,
    deps: [Jidoka.{Authentication, Mailer, Repo, Storage}],
    exports: [Scope, Token, User]

  @moduledoc "Owner account state."

  alias AshAuthentication.Strategy.MagicLink
  alias Jidoka.Accounts.{AccessStore, Store, User}
  alias Jidoka.Accounts.MagicLinkSender

  @doc "Returns the single owner account when it exists."
  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner, do: Store.owner()

  @doc "Reports the configured sign-in options without account identifiers or secrets."
  def sign_in_configuration do
    %{
      profile: Jidoka.Authentication.profile(),
      local_device?: Jidoka.Authentication.local_device_authentication?(),
      password_registration?: Jidoka.Authentication.password_registration?(),
      owner_configured?: is_binary(Application.get_env(:jidoka, :owner_email)),
      email_delivery?: Application.get_env(:jidoka, :auth_mail_delivery, false),
      oauth_providers:
        :jidoka |> Application.get_env(:auth_providers, %{}) |> Map.keys() |> Enum.sort()
    }
  end

  @doc "Counts active host bindings and usable Link credentials for the owner."
  defdelegate owner_access_counts(owner_id), to: AccessStore, as: :counts

  @doc "Returns true when the user owns this Jidoka node."
  @spec owner?(term()) :: boolean()
  def owner?(%User{node_owner: true}), do: true
  def owner?(_user), do: false

  @doc "Claims the one local owner account."
  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :invalid_owner | :owner_exists}
  def claim_local_owner(name, email), do: Store.claim_local_owner(name, email)

  @doc "Provisions the configured owner when the request gives that email."
  def provision_owner_for_email(email) when is_binary(email) do
    with configured when is_binary(configured) <- Application.get_env(:jidoka, :owner_email),
         true <- String.downcase(configured) == String.downcase(String.trim(email)),
         {:ok, nil} <- owner() do
      Store.claim_local_owner("Owner", configured)
    else
      _other -> :ok
    end
  end

  @doc """
  Returns the owner email for sign-in without mail delivery.

  This applies only when the mailer keeps mail in local memory and the
  sign-in origin is a loopback address.
  """
  def local_sign_in_email do
    with true <- Application.get_env(:jidoka, Jidoka.Mailer)[:adapter] == Swoosh.Adapters.Local,
         origin when is_binary(origin) <- Application.get_env(:jidoka, :auth_origin),
         %URI{host: host} when is_binary(host) <- URI.parse(origin),
         true <-
           host in ["localhost", "127.0.0.1", "::1"] or String.ends_with?(host, ".localhost"),
         email when is_binary(email) <- Application.get_env(:jidoka, :owner_email) do
      email
    else
      _other -> nil
    end
  end

  @doc "Builds a sign-in link for the owner when sign-in works without mail delivery."
  def local_sign_in_link(email) when is_binary(email) do
    with configured when is_binary(configured) <- local_sign_in_email(),
         true <- String.downcase(configured) == String.downcase(String.trim(email)),
         {:ok, %User{email: owner_email} = owner} <- owner(),
         true <- String.downcase(to_string(owner_email)) == String.downcase(configured),
         strategy = AshAuthentication.Info.strategy!(User, :magic_link),
         {:ok, token} <-
           MagicLink.request_token_for(strategy, owner) do
      {:ok, MagicLinkSender.url(token, Application.fetch_env!(:jidoka, :auth_origin))}
    else
      _other -> :error
    end
  end

  def local_sign_in_link(_email), do: :error

  @doc "Binds a verified host account to the installation owner from trusted code."
  def bind_host_owner(namespace, subject, email)
      when is_binary(namespace) and is_binary(subject) and is_binary(email) do
    with {:ok, %User{id: id, email: owner_email}} <- ensure_owner(email),
         true <- String.downcase(to_string(owner_email)) == String.downcase(email) do
      AccessStore.bind("host:" <> namespace, subject, id)
    else
      _other -> {:error, :owner_binding_failed}
    end
  end

  defp ensure_owner(email) do
    case owner() do
      {:ok, nil} ->
        case Store.claim_local_owner("Owner", email) do
          {:error, :owner_exists} -> owner()
          result -> result
        end

      result ->
        result
    end
  end

  @doc false
  def resolve_host_owner(namespace, subject) when is_binary(namespace),
    do: AccessStore.resolve("host:" <> namespace, subject)

  @doc "Withdraws a host binding and denies further use of credentials it issued."
  def revoke_host_owner(namespace, subject) when is_binary(namespace) and is_binary(subject),
    do: AccessStore.revoke_binding("host:" <> namespace, subject)

  @doc false
  def issue_link_credential(owner_id, binding_id, label, transport, grants),
    do: AccessStore.issue(owner_id, binding_id, label, transport, grants)

  @doc false
  def list_link_credentials(owner_id, binding_id), do: AccessStore.list(owner_id, binding_id)

  @doc false
  def revoke_link_credential(owner_id, binding_id, id),
    do: AccessStore.revoke(owner_id, binding_id, id)

  @doc false
  def authenticate_link_credential(token, transport),
    do: AccessStore.authenticate(token, transport)

  @doc false
  def link_credential_active?(id), do: AccessStore.active?(id)

  @doc "Changes the display name for one user."
  @spec set_name(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :invalid_name}
  def set_name(%User{} = user, name), do: Store.set_name(user, name)
end
