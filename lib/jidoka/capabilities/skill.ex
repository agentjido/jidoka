defmodule Jidoka.Capabilities.Skill do
  @moduledoc "A trusted Jido AI `SKILL.md` entry in the capability library."

  @enforce_keys [:name, :description]
  defstruct @enforce_keys

  @type t :: %__MODULE__{name: String.t(), description: String.t()}

  @doc "Returns the packaged root that contains trusted Skills."
  @spec root() :: Path.t()
  def root, do: Application.app_dir(:jidoka, "priv/skills")

  @doc "Discovers packaged Skills through the Jido AI Skill reader."
  @spec discover() :: {:ok, [t()]} | {:error, term()}
  def discover do
    with {:ok, skills} <- Jido.AI.Skill.discover([root()]) do
      {:ok, Enum.map(skills, &struct!(__MODULE__, &1))}
    end
  end
end
