defmodule Jidoka.Capabilities.Library do
  @moduledoc "Discovery and resolution for all capabilities known to Jidoka."

  alias Jidoka.Capabilities.{Catalog, Manifest}

  @type resolved :: %{
          required(:id) => String.t(),
          required(:vsn) => pos_integer(),
          required(:kind) => atom(),
          required(:target) => term()
        }

  @doc "Lists every capability without exposing executable targets."
  @spec list(Catalog.server()) :: [map()]
  def list(server \\ Catalog) do
    server
    |> Catalog.manifests()
    |> Enum.map(&Manifest.public/1)
  end

  @doc "Resolves an exact reference or the latest version of one ID."
  @spec resolve(term(), Catalog.server()) :: {:ok, resolved()} | {:error, term()}
  def resolve(reference, server \\ Catalog) do
    with {:ok, {id, vsn}} <- normalize_reference(reference, server),
         {:ok, {kind, target}} <- Catalog.fetch({id, vsn}, server) do
      {:ok, %{id: id, vsn: vsn, kind: kind, target: target}}
    end
  end

  @doc "Returns one public capability manifest by exact or latest reference."
  @spec describe(term(), Catalog.server()) :: {:ok, map()} | {:error, term()}
  def describe(reference, server \\ Catalog) do
    with {:ok, capability} <- resolve(reference, server),
         {:ok, manifest} <- Catalog.manifest({capability.id, capability.vsn}, server) do
      {:ok, Manifest.public(manifest)}
    end
  end

  @doc "Returns current readiness by exact or latest reference."
  @spec readiness(term(), Catalog.server()) :: {:ok, map()} | {:error, term()}
  def readiness(reference, server \\ Catalog) do
    with {:ok, capability} <- resolve(reference, server),
         do: Catalog.readiness({capability.id, capability.vsn}, server)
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
end
