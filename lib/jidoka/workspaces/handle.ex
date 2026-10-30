defmodule Jidoka.Workspaces.Handle do
  @moduledoc "An owned Jidoka workspace resource."

  @enforce_keys [:id, :resource]
  defstruct [:id, :resource]

  @type t :: %__MODULE__{
          id: String.t(),
          resource: Jido.Workspace.t()
        }
end
