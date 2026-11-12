defmodule JidokaOps.Principal do
  @moduledoc "The authenticated identity used for one JidokaOps operation."

  alias Jidoka.Accounts
  alias Jidoka.Accounts.{Scope, User}

  @enforce_keys [:kind, :id]
  defstruct [:kind, :id]

  @type t :: %__MODULE__{kind: :agent | :owner, id: String.t()}

  @doc "Builds an Agent principal from trusted Jido execution context."
  @spec agent(map()) :: {:ok, t()} | {:error, :invalid_principal}
  def agent(%{agent_id: id}) when is_binary(id) and byte_size(id) > 0,
    do: {:ok, %__MODULE__{kind: :agent, id: id}}

  def agent(_context), do: {:error, :invalid_principal}

  @doc "Builds an owner principal from one authenticated account scope."
  @spec owner(Scope.t()) :: {:ok, t()} | {:error, :invalid_principal}
  def owner(%Scope{user: %User{id: id} = user}) when is_binary(id) do
    if Accounts.owner?(user),
      do: {:ok, %__MODULE__{kind: :owner, id: id}},
      else: {:error, :invalid_principal}
  end

  def owner(_scope), do: {:error, :invalid_principal}
end
