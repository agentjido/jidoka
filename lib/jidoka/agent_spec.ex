defmodule Jidoka.AgentSpec do
  @moduledoc """
  Builds greeter requests for the sample Agent LiveView.

  This module owns sample presets and form validation. `Jidoka.AgentDefinition`
  owns the general data-defined Agent contract.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Jidoka.Capabilities

  @presets [
    %{id: "alice", name: "Alice", note: "A careful first greeter."},
    %{id: "bob", name: "Bob", note: "A direct and friendly greeter."},
    %{id: "charlie", name: "Charlie", note: "A curious third greeter."}
  ]

  @primary_key false
  embedded_schema do
    field :id, :string
    field :name, :string
  end

  @doc "Returns the sample Agent presets."
  @spec presets() :: [map()]
  def presets, do: @presets

  @doc "Returns a changeset for the sample Agent form."
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(attrs \\ %{}) do
    %__MODULE__{}
    |> cast(attrs, [:id, :name])
    |> update_change(:id, &String.trim/1)
    |> update_change(:name, &String.trim/1)
    |> validate_required([:id, :name])
    |> validate_length(:id, max: 64)
    |> validate_length(:name, max: 80)
    |> validate_format(:id, ~r/^[a-z][a-z0-9_-]*$/,
      message: "must start with a letter and use lowercase letters, numbers, - or _"
    )
  end

  @doc "Validates sample form input and returns a greeter creation request."
  @spec request(map()) :: {:ok, map()} | {:error, Ecto.Changeset.t()}
  def request(attrs) do
    attrs
    |> changeset()
    |> apply_action(:insert)
    |> request_from_result()
  end

  @doc "Returns the creation request for one named sample preset."
  @spec preset_request(String.t()) :: {:ok, map()} | {:error, :unknown_agent_preset}
  def preset_request(id) when is_binary(id) do
    case Enum.find(@presets, &(&1.id == id)) do
      nil -> {:error, :unknown_agent_preset}
      preset -> {:ok, Capabilities.greeter_request(preset.id, preset.name)}
    end
  end

  def preset_request(_id), do: {:error, :unknown_agent_preset}

  defp request_from_result({:ok, spec}),
    do: {:ok, Capabilities.greeter_request(spec.id, spec.name)}

  defp request_from_result({:error, changeset}), do: {:error, changeset}
end
