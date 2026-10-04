defmodule JidokaWeb.AgentLive.Form do
  @moduledoc false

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
    field :kind, :string, default: "greeter"
  end

  @doc false
  def presets, do: @presets

  @doc false
  def changeset(attrs \\ %{}) do
    %__MODULE__{}
    |> cast(attrs, [:id, :name, :kind])
    |> update_change(:id, &String.trim/1)
    |> update_change(:name, &String.trim/1)
    |> validate_required([:id, :name, :kind])
    |> validate_inclusion(:kind, ["greeter", "assistant"])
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
    case Enum.find(@presets, &(&1.id == id)) do
      nil -> {:error, :unknown_agent_preset}
      preset -> {:ok, Capabilities.greeter_request(preset.id, preset.name)}
    end
  end

  def preset_request(_id), do: {:error, :unknown_agent_preset}

  defp request_from_result({:ok, %{kind: "greeter"} = form}),
    do: {:ok, Capabilities.greeter_request(form.id, form.name)}

  defp request_from_result({:ok, %{kind: "assistant"} = form}),
    do: {:ok, Capabilities.assistant_request(form.id, form.name)}

  defp request_from_result({:error, changeset}), do: {:error, changeset}
end
