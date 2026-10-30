defmodule Jidoka.Accounts.Store do
  @moduledoc "Closed persistence boundary for owner account state."

  alias Jidoka.Accounts.{Domain, User}

  @storage_error :accounts_storage_error

  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner do
    query =
      User
      |> Ash.Query.select([:id, :account_slot, :email, :name, :onboarding_completed_at])
      |> Ash.Query.limit(1)

    case Ash.read(query, domain: Domain, authorize?: false) do
      {:ok, []} -> {:ok, nil}
      {:ok, [owner | _rest]} -> {:ok, owner}
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :owner_exists}
  def claim_local_owner(name, email) when is_binary(name) and is_binary(email) do
    with {:ok, nil} <- owner() do
      User
      |> Ash.Changeset.for_create(:claim_local_owner, %{name: name, email: email})
      |> Ash.create(domain: Domain, authorize?: false)
      |> case do
        {:ok, %User{} = user} -> {:ok, user}
        {:error, _reason} -> {:error, @storage_error}
      end
    else
      {:ok, %User{}} -> {:error, :owner_exists}
      {:error, _reason} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @spec set_name(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error}
  def set_name(%User{} = user, name) when is_binary(name) do
    user
    |> Ash.Changeset.for_update(:set_name, %{name: name})
    |> Ash.update(domain: Domain, authorize?: false)
    |> case do
      {:ok, %User{} = user} -> {:ok, user}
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
