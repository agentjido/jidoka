defmodule Jidoka.Accounts.Store do
  @moduledoc "Closed persistence boundary for owner account state."

  alias Jidoka.Accounts.{Domain, User}

  @storage_error :accounts_storage_error

  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner do
    query =
      User
      |> Ash.Query.select([:id, :account_slot, :onboarding_completed_at])
      |> Ash.Query.limit(1)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, []} -> {:ok, nil}
      {:ok, [owner | _rest]} -> {:ok, owner}
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @spec complete_onboarding(User.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error}
  def complete_onboarding(%User{} = user) do
    user
    |> Ash.Changeset.for_update(:complete_onboarding, %{})
    |> Ash.update(domain: Domain, authorize?: false)
    |> case do
      {:ok, %User{} = user} -> {:ok, user}
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end
end
