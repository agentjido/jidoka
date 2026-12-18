defmodule Jidoka.Accounts.Store do
  @moduledoc "Closed persistence boundary for owner account state."

  alias Jidoka.Accounts.{Domain, User}

  @storage_error :accounts_storage_error

  @doc "Reads the owner of this node."
  @spec owner() :: {:ok, User.t() | nil} | {:error, :accounts_storage_error}
  def owner do
    User
    |> Ash.Query.for_read(:owner)
    |> Ash.read_one(domain: Domain, authorize?: false)
    |> case do
      {:ok, nil} -> {:ok, nil}
      {:ok, %User{} = owner} -> {:ok, owner}
      {:error, _reason} -> {:error, @storage_error}
    end
  end

  @doc "Creates the local device owner."
  @spec claim_local_owner(String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :invalid_owner | :owner_exists}
  def claim_local_owner(name, email) when is_binary(name) and is_binary(email) do
    case owner() do
      {:ok, nil} ->
        create_local_owner(name, email)

      {:ok, %User{}} ->
        {:error, :owner_exists}

      {:error, _reason} ->
        {:error, @storage_error}
    end
  end

  @doc "Changes the displayed name of a user."
  @spec set_name(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, :accounts_storage_error | :invalid_name}
  def set_name(%User{} = user, name) when is_binary(name) do
    changeset = Ash.Changeset.for_update(user, :set_name, %{name: name})

    if changeset.valid? do
      changeset
      |> Ash.update(domain: Domain, authorize?: false)
      |> case do
        {:ok, %User{} = user} -> {:ok, user}
        {:error, _reason} -> {:error, @storage_error}
      end
    else
      {:error, :invalid_name}
    end
  end

  defp create_local_owner(name, email) do
    changeset =
      Ash.Changeset.for_create(User, :claim_local_owner, %{name: name, email: email})

    if changeset.valid? do
      changeset
      |> Ash.create(domain: Domain, authorize?: false)
      |> case do
        {:ok, %User{} = user} -> {:ok, user}
        {:error, _reason} -> claim_conflict_or_storage_error()
      end
    else
      {:error, :invalid_owner}
    end
  end

  defp claim_conflict_or_storage_error do
    case owner() do
      {:ok, %User{}} -> {:error, :owner_exists}
      {:ok, nil} -> {:error, @storage_error}
      {:error, _reason} -> {:error, @storage_error}
    end
  end
end
