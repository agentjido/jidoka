defmodule Jidoka.Accounts do
  use Boundary,
    deps: [Jidoka.{Authentication, Repo, Storage}],
    exports: [Scope, Token, User]

  @moduledoc "Owner account state."

  alias Jidoka.Accounts.{Store, User}

  @doc "Returns the single owner account when it exists."
  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner, do: Store.owner()

  @doc "Returns true when the user owns this Jidoka node."
  @spec owner?(term()) :: boolean()
  def owner?(%User{node_owner: true}), do: true
  def owner?(_user), do: false

  @doc "Claims the one local owner account."
  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :invalid_owner | :owner_exists}
  def claim_local_owner(name, email), do: Store.claim_local_owner(name, email)

  @doc "Changes the display name for one user."
  @spec set_name(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :invalid_name}
  def set_name(%User{} = user, name), do: Store.set_name(user, name)
end
