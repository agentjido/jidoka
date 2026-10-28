defmodule Jidoka.Accounts do
  @moduledoc "Account state and onboarding operations."

  alias Jidoka.Accounts.{Domain, User}

  @spec onboarding_required?(User.t()) :: boolean()
  def onboarding_required?(%User{onboarding_completed_at: nil}) do
    Jidoka.Authentication.profile() == :desktop
  end

  def onboarding_required?(%User{}), do: false

  @spec complete_onboarding(User.t()) :: {:ok, User.t()} | {:error, Ash.Error.t()}
  def complete_onboarding(%User{} = user) do
    user
    |> Ash.Changeset.for_update(:complete_onboarding, %{})
    |> Ash.update(domain: Domain, authorize?: false)
  end
end
