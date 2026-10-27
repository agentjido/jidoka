defmodule Jidoka.Accounts.Scope do
  @moduledoc "The authenticated user and deployment profile for one request."

  alias Jidoka.Accounts.User

  defstruct [:user, :profile]

  @type t :: %__MODULE__{user: User.t(), profile: :desktop | :hosted}

  @spec for_user(User.t()) :: t()
  def for_user(%User{} = user) do
    %__MODULE__{user: user, profile: Jidoka.Authentication.profile()}
  end
end
