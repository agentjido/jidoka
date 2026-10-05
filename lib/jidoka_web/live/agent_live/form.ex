defmodule JidokaWeb.AgentLive.Form do
  @moduledoc false

  use Ecto.Schema

  import Ecto.Changeset

  alias Jidoka.Seeds

  @primary_key false
  embedded_schema do
    field :id, :string
    field :name, :string
    field :kind, :string, default: "greeter"
  end

  @doc false
  def presets do
    case Seeds.agent_documents() do
      {:ok, documents} ->
        Enum.map(documents, fn document ->
          %{
            id: document["id"],
            name: document["name"],
            note: document["description"]
          }
        end)

      {:error, _reason} ->
        []
    end
  end

  @doc false
  def changeset(attrs \\ %{}) do
    %__MODULE__{}
    |> cast(attrs, [:id, :name, :kind])
    |> update_change(:id, &String.trim/1)
    |> update_change(:name, &String.trim/1)
    |> validate_required([:id, :name, :kind])
    |> validate_inclusion(:kind, ["greeter"])
    |> validate_length(:id, max: 64)
    |> validate_length(:name, max: 80)
    |> validate_format(:id, ~r/^[a-z][a-z0-9_-]*$/,
      message: "must start with a letter and use lowercase letters, numbers, - or _"
    )
  end

  @doc false
  def request(attrs) do
    attrs
    |> changeset()
    |> apply_action(:insert)
    |> request_from_result()
  end

  @doc false
  def preset_request(id) when is_binary(id) do
    case Seeds.agent_document(id) do
      {:ok, document} -> {:ok, document}
      {:error, :unknown_agent_template} -> {:error, :unknown_agent_preset}
      {:error, _reason} = error -> error
    end
  end

  def preset_request(_id), do: {:error, :unknown_agent_preset}

  defp request_from_result({:ok, %{kind: "greeter"} = form}) do
    with {:ok, template} <- Seeds.agent_document("alice") do
      {:ok,
       template
       |> Map.put("id", form.id)
       |> Map.put("name", form.name)
       |> Map.put("description", "A data-defined Jidoka greeting Agent")
       |> put_in(["initial_state", "label"], form.name)}
    end
  end

  defp request_from_result({:error, changeset}), do: {:error, changeset}
end
