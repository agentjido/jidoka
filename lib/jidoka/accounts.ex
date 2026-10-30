defmodule Jidoka.Accounts do
  use Boundary,
    deps: [Jidoka.{Authentication, Repo, Storage}],
    exports: [Scope, Token, User]

  @moduledoc "Owner account state and onboarding audit operations."

  alias Jidoka.Accounts.{Store, User}

  @doc "Returns the single owner account when it exists."
  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner, do: Store.owner()

  @doc "Claims the one local owner account."
  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :owner_exists}
  def claim_local_owner(name, email), do: Store.claim_local_owner(name, email)

  @spec set_name(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error}
  def set_name(%User{} = user, name), do: Store.set_name(user, name)

  @spec complete_onboarding(User.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error}
  def complete_onboarding(%User{} = user), do: Store.complete_onboarding(user)

  @doc false
  @spec load_development_seed() :: :ok | {:error, term()}
  def load_development_seed, do: Jidoka.Accounts.DevelopmentSeed.load()
end
