defmodule Jidoka.AgentSpec do
  @moduledoc """
  The durable desired specification for one Jidoka topology member.

  The portable definition and initial state are stored separately from the
  Agent's committed runtime state. `enabled` controls topology membership.
  `activation` selects eager boot or lazy first use.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Jidoka.AgentDefinition

  @primary_key {:id, :string, autogenerate: false}
  @derive {Jason.Encoder,
           only: [:id, :name, :description, :definition, :initial_state, :enabled, :activation]}
  schema "agent_specs" do
    field :name, :string
    field :description, :string, default: ""
    field :definition, :map
    field :initial_state, :map, default: %{}
    field :enabled, :boolean, default: true
    field :activation, Ecto.Enum, values: [:eager, :lazy], default: :lazy
    field :lock_version, :integer, default: 1

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @doc "Builds a stored specification from a validated authoring request."
  @spec create_changeset(map() | AgentDefinition.t(), keyword()) :: Ecto.Changeset.t()
  def create_changeset(request, opts \\ [])

  def create_changeset(%AgentDefinition{} = request, opts) when is_list(opts) do
    document = request.document

    changeset(%__MODULE__{}, %{
      id: document["id"],
      name: document["name"],
      description: document["description"],
      definition: Map.drop(document, ["id", "name", "description", "initial_state"]),
      initial_state: document["initial_state"],
      enabled: Keyword.get(opts, :enabled, true),
      activation: Keyword.get(opts, :activation, :lazy)
    })
  end

  def create_changeset(attrs, opts) when is_map(attrs) and is_list(opts) do
    case AgentDefinition.new(attrs) do
      {:ok, request} -> create_changeset(request, opts)
      {:error, error} -> invalid_definition(error)
    end
  end

  def create_changeset(_attrs, _opts), do: invalid_definition(:invalid_agent_definition)

  @doc "Validates fields that are safe to store as desired Agent data."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(spec, attrs) do
    spec
    |> cast(attrs, [
      :id,
      :name,
      :description,
      :definition,
      :initial_state,
      :enabled,
      :activation
    ])
    |> validate_required([:id, :name, :definition, :initial_state, :enabled, :activation])
    |> validate_length(:id, max: 64)
    |> validate_length(:name, max: 200)
    |> validate_length(:description, max: 200)
    |> validate_format(:id, ~r/^[a-z][a-z0-9_-]*$/)
    |> unique_constraint(:id)
  end

  @doc "Reconstructs the portable authoring document for compilation."
  @spec document(t()) :: map()
  def document(%__MODULE__{} = spec) do
    spec.definition
    |> Map.put("id", spec.id)
    |> Map.put("name", spec.name)
    |> Map.put("description", spec.description)
    |> Map.put("initial_state", spec.initial_state)
  end

  defp invalid_definition(error) do
    message = if is_exception(error), do: Exception.message(error), else: "is invalid"

    %__MODULE__{}
    |> change()
    |> add_error(:definition, message)
  end
end
