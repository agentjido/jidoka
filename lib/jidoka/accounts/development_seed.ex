defmodule Jidoka.Accounts.DevelopmentSeed do
  @moduledoc """
  Creates the optional owner account used by local development.

  The seed is idempotent. It never changes an owner that is already present.
  """

  require Logger

  alias Jidoka.Accounts.{Domain, User}

  @doc "Creates the configured development owner when the database is empty."
  @spec load() :: :ok | {:error, term()}
  def load do
    case Application.get_env(:jidoka, :development_owner_seed) do
      nil -> :ok
      config when is_list(config) -> ensure_owner(config)
    end
  end

  @doc false
  @spec ensure_owner(keyword()) :: :ok | {:error, term()}
  def ensure_owner(config) do
    with {:ok, users} <- Ash.read(User, domain: Domain, authorize?: false) do
      seed_empty_database(users, config)
    end
  end

  defp seed_empty_database([], config) do
    email = Keyword.fetch!(config, :email)
    password = Keyword.fetch!(config, :password)
    strategy = AshAuthentication.Info.strategy!(User, Jidoka.Authentication.strategy())

    params =
      %{"email" => email, "password" => password}
      |> maybe_confirm_password(strategy, password)

    with {:ok, user} <- AshAuthentication.Strategy.action(strategy, :register, params),
         {:ok, _user} <- Jidoka.Accounts.complete_onboarding(user) do
      Logger.info("Created the local development owner #{email}")
      :ok
    end
  end

  defp seed_empty_database([_owner | _], _config), do: :ok

  defp maybe_confirm_password(params, strategy, password) do
    if strategy.confirmation_required? do
      Map.put(params, "password_confirmation", password)
    else
      params
    end
  end
end
