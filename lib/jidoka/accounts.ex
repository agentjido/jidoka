defmodule Jidoka.Accounts do
  @moduledoc "Owner account state and onboarding audit operations."

  alias Jidoka.Accounts.{Store, User}

  @doc "Returns the single owner account when it exists."
  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner, do: Store.owner()

  @spec complete_onboarding(User.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error}
  def complete_onboarding(%User{} = user), do: Store.complete_onboarding(user)
end
