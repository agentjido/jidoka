defmodule Jidoka.Accounts.Scope do
  @moduledoc "The authenticated user and deployment profile for one request."

  alias Jidoka.Accounts.User

  defstruct [:user, :profile, :binding_id]

  @type t :: %__MODULE__{
          user: User.t(),
          profile: :desktop | :hosted,
          binding_id: String.t() | nil
        }

  @doc "Builds the account scope for a user."
  @spec for_user(User.t()) :: t()
  def for_user(%User{} = user) do
    %__MODULE__{user: user, profile: Jidoka.Authentication.profile()}
  end
end
