defmodule Jidoka.Capabilities.Library do
  @moduledoc "Discovery and resolution for all capabilities known to Jidoka."

  alias Jidoka.Capabilities.Catalog

  @type resolved :: %{
          required(:id) => String.t(),
          required(:vsn) => pos_integer(),
          required(:kind) => atom(),
          required(:target) => term()
        }

  @doc "Lists every capability without exposing executable targets."
  @spec list(Catalog.server()) :: [map()]
  def list(server \\ Catalog) do
    Enum.map(Catalog.entries(server), fn {{id, vsn}, {kind, target}} ->
      details = details(kind, target, id)

      %{
        "id" => id,
        "vsn" => vsn,
        "kind" => Atom.to_string(kind),
        "name" => details.name,
        "description" => details.description,
        "assignable_to_agent" => kind in [:action, :flow, :plugin, :profile, :skill]
      }
    end)
  end

  @doc "Resolves an exact reference or the latest version of one ID."
  @spec resolve(term(), Catalog.server()) :: {:ok, resolved()} | {:error, term()}
  def resolve(reference, server \\ Catalog) do
    with {:ok, {id, vsn}} <- normalize_reference(reference, server),
         {:ok, {kind, target}} <- Catalog.fetch({id, vsn}, server) do
      {:ok, %{id: id, vsn: vsn, kind: kind, target: target}}
    end
  end

  defp normalize_reference(id, server) when is_binary(id) do
    case latest_reference(id, server) do
      nil -> {:error, {:unknown_capability, id}}
      reference -> {:ok, reference}
    end
  end

  defp normalize_reference(%{"id" => id, "vsn" => vsn} = reference, _server)
       when map_size(reference) == 2 and is_binary(id) and is_integer(vsn) and vsn > 0,
       do: {:ok, {id, vsn}}

  defp normalize_reference(%{id: id, vsn: vsn} = reference, _server)
       when map_size(reference) == 2 and is_binary(id) and is_integer(vsn) and vsn > 0,
       do: {:ok, {id, vsn}}

  defp normalize_reference({id, vsn}, _server)
       when is_binary(id) and is_integer(vsn) and vsn > 0,
       do: {:ok, {id, vsn}}

  defp normalize_reference(reference, _server),
    do: {:error, {:invalid_capability_reference, reference}}

  defp latest_reference(id, server) do
    server
    |> Catalog.entries()
    |> Enum.flat_map(fn
      {{^id, vsn}, _entry} -> [{id, vsn}]
      {_reference, _entry} -> []
    end)
    |> List.last()
  end

  defp details(kind, target, _id) when kind in [:action, :flow] do
    contract = target.authoring_contract()
    %{name: contract["name"], description: contract["description"]}
  end

  defp details(:agent, target, _id) do
    definition = target.definition()
    %{name: definition.name, description: definition.description}
  end

  defp details(:profile, target, _id),
    do: %{name: target.name(), description: target.description()}

  defp details(:skill, target, _id),
    do: %{name: target.name, description: target.description}

  defp details(_kind, target, id) when is_atom(target) do
    %{
      name: callback(target, :name) || display_name(id),
      description: callback(target, :description)
    }
  end

  defp details(_kind, _target, id), do: %{name: display_name(id), description: nil}

  defp callback(module, callback) do
    if function_exported?(module, callback, 0), do: apply(module, callback, []), else: nil
  end

  defp display_name(id) do
    id
    |> String.split(["/", "."])
    |> List.last()
    |> String.replace(["-", "_"], " ")
  end
end
