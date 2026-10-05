defmodule Jidoka.Agents.Agent do
  @moduledoc """
  The current projection of one data-defined Jidoka Agent.

  Agent events are the durable source. This schema is the rebuildable view
  that the loader uses as the desired topology state.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Jidoka.Agents.{Lowerer, Lowering}

  @primary_key {:id, :string, autogenerate: false}
  @derive {Jason.Encoder,
           only: [
             :id,
             :name,
             :description,
             :definition,
             :initial_state,
             :enabled,
             :activation,
             :version
           ]}
  schema "jidoka_agents" do
    field :name, :string
    field :description, :string, default: ""
    field :definition, :map
    field :initial_state, :map, default: %{}
    field :enabled, :boolean, default: false
    field :activation, Ecto.Enum, values: [:eager, :lazy], default: :lazy
    field :version, :integer, default: 1

    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}

  @doc "Builds the first projection from a lowered Agent document."
  @spec create_changeset(map() | Lowering.t(), keyword()) :: Ecto.Changeset.t()
  def create_changeset(request, opts \\ [])

  def create_changeset(%Lowering{} = request, opts) when is_list(opts) do
    document = request.document

    stored_changeset(%__MODULE__{}, %{
      id: document["id"],
      name: document["name"],
      description: document["description"],
      definition: Map.drop(document, ["id", "name", "description", "initial_state"]),
      initial_state: document["initial_state"],
      enabled: Keyword.get(opts, :enabled, false),
      activation: Keyword.get(opts, :activation, :lazy),
      version: Keyword.get(opts, :version, 1)
    })
  end

  def create_changeset(attrs, opts) when is_map(attrs) and is_list(opts) do
    case Lowerer.lower(attrs) do
      {:ok, request} -> create_changeset(request, opts)
      {:error, error} -> invalid_definition(error)
    end
  end

  def create_changeset(_attrs, _opts), do: invalid_definition(:invalid_agent_definition)

  @doc "Marks the projected Agent as started at the next event version."
  @spec start_changeset(t()) :: Ecto.Changeset.t()
  def start_changeset(%__MODULE__{} = agent) do
    agent
    |> change(enabled: true, version: agent.version + 1)
    |> validate_number(:version, greater_than: 1)
  end

  @doc "Returns the portable Agent definition stored by the projection."
  @spec document(t()) :: map()
  def document(%__MODULE__{} = agent) do
    agent.definition
    |> Map.put("id", agent.id)
    |> Map.put("name", agent.name)
    |> Map.put("description", agent.description)
    |> Map.put("initial_state", agent.initial_state)
  end

  @doc "Returns the event payload that can rebuild this projection."
  @spec event_data(t()) :: map()
  def event_data(%__MODULE__{} = agent) do
    %{
      "definition" => document(agent),
      "enabled" => agent.enabled,
      "activation" => Atom.to_string(agent.activation)
    }
  end

  defp stored_changeset(agent, attrs) do
    agent
    |> cast(attrs, [
      :id,
      :name,
      :description,
      :definition,
      :initial_state,
      :enabled,
      :activation,
      :version
    ])
    |> validate_required([
      :id,
      :name,
      :definition,
      :initial_state,
      :enabled,
      :activation,
      :version
    ])
    |> validate_length(:id, max: 64)
    |> validate_length(:name, max: 200)
    |> validate_length(:description, max: 500)
    |> validate_format(:id, ~r/^[a-z][a-z0-9_-]*$/)
    |> validate_number(:version, greater_than: 0)
    |> unique_constraint(:id)
  end

  defp invalid_definition(error) do
    message = if is_exception(error), do: Exception.message(error), else: "is invalid"

    %__MODULE__{}
    |> change()
    |> add_error(:definition, message)
  end
end
