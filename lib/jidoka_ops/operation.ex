defmodule JidokaOps.Operation do
  @moduledoc "A versioned operation that has explicit principal and surface policy."

  @type surface :: :jido_action | :mcp
  @type principal_kind :: :agent | :owner
  @type operation_reference :: String.t() | {String.t(), pos_integer()}
  @type handler :: {module(), atom()}

  @enforce_keys [
    :id,
    :vsn,
    :name,
    :description,
    :handler,
    :principals,
    :surfaces,
    :effect,
    :risk
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          vsn: pos_integer(),
          name: String.t(),
          description: String.t(),
          handler: handler(),
          principals: [principal_kind()],
          surfaces: %{optional(surface()) => map()},
          effect: :read | :write,
          risk: :low | :medium | :high
        }

  @spec public(t()) :: map()
  def public(%__MODULE__{} = operation) do
    %{
      "description" => operation.description,
      "effect" => Atom.to_string(operation.effect),
      "id" => operation.id,
      "name" => operation.name,
      "principals" => Enum.map(operation.principals, &Atom.to_string/1),
      "risk" => Atom.to_string(operation.risk),
      "surfaces" =>
        operation.surfaces |> Map.keys() |> Enum.sort() |> Enum.map(&Atom.to_string/1),
      "vsn" => operation.vsn
    }
  end

  @spec available_on?(t(), surface()) :: boolean()
  def available_on?(%__MODULE__{surfaces: surfaces}, surface), do: Map.has_key?(surfaces, surface)

  @spec surface_name(t(), surface()) :: String.t() | nil
  def surface_name(%__MODULE__{surfaces: surfaces}, surface) do
    case Map.get(surfaces, surface) do
      %{name: name} when is_binary(name) -> name
      _metadata -> nil
    end
  end

  @spec mcp_tool!(t()) :: map()
  def mcp_tool!(%__MODULE__{description: description, surfaces: %{mcp: metadata}}) do
    %{
      name: Map.fetch!(metadata, :name),
      description: description,
      inputSchema: Map.fetch!(metadata, :input_schema),
      annotations: Map.fetch!(metadata, :annotations)
    }
  end
end
