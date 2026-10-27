defmodule Jidoka.MCP.Catalog do
  @moduledoc """
  Provides the read-only Jido Connect catalog used by MCP clients.

  This module exposes catalog metadata only. It does not execute a catalog
  item or change Jidoka state.
  """

  alias Jido.Connect.Catalog, as: ConnectCatalog
  alias Jido.Connect.Catalog.{Item, ItemSearchResult}

  @default_limit 50
  @max_limit 200

  @type error :: %{code: String.t(), message: String.t()}

  @doc "Returns one page of catalog item summaries."
  @spec list(map()) :: {:ok, map()} | {:error, error()}
  def list(params \\ %{})

  def list(params) when is_map(params) do
    with {:ok, filters} <- filters(params),
         {:ok, offset, limit} <- page(params) do
      items = ConnectCatalog.items() |> filter(filters)

      {:ok,
       %{
         "items" => items |> Enum.slice(offset, limit) |> Enum.map(&summary/1),
         "limit" => limit,
         "offset" => offset,
         "total" => length(items)
       }}
    end
  end

  def list(_params), do: invalid("invalid_arguments", "Arguments must be an object.")

  @doc "Searches catalog items and returns one page of ranked summaries."
  @spec search(map()) :: {:ok, map()} | {:error, error()}
  def search(params) when is_map(params) do
    with {:ok, query} <- required_string(params, "query"),
         {:ok, filters} <- filters(params),
         {:ok, offset, limit} <- page(params),
         results when is_list(results) <- ConnectCatalog.search_items(query) do
      results = filter_results(results, filters)

      {:ok,
       %{
         "items" =>
           results
           |> Enum.slice(offset, limit)
           |> Enum.map(&search_summary/1),
         "limit" => limit,
         "offset" => offset,
         "query" => query,
         "total" => length(results)
       }}
    else
      {:error, %{code: _code, message: _message}} = error -> error
      {:error, _error} -> invalid("catalog_error", "The catalog search failed.")
    end
  end

  def search(_params), do: invalid("invalid_arguments", "Arguments must be an object.")

  @doc "Returns the complete public description for one catalog item."
  @spec get(map()) :: {:ok, map()} | {:error, error()}
  def get(params) when is_map(params) do
    with {:ok, ref} <- required_string(params, "ref"),
         {:ok, item} <- ConnectCatalog.lookup_item(ref) do
      {:ok, %{"item" => item |> ConnectCatalog.to_map() |> json_safe()}}
    else
      {:error, %{code: _code, message: _message}} = error -> error
      {:error, _error} -> invalid("item_not_found", "No catalog item matches the supplied ref.")
    end
  end

  def get(_params), do: invalid("invalid_arguments", "Arguments must be an object.")

  defp filters(params) do
    with {:ok, type} <- optional_type(value(params, "type")),
         {:ok, provider} <- optional_string(value(params, "provider"), "provider") do
      {:ok, %{provider: provider, type: type}}
    end
  end

  defp optional_type(nil), do: {:ok, nil}
  defp optional_type("action"), do: {:ok, :action}
  defp optional_type("trigger"), do: {:ok, :trigger}

  defp optional_type(_type) do
    invalid("invalid_type", "Type must be action or trigger.")
  end

  defp optional_string(nil, _field), do: {:ok, nil}

  defp optional_string(value, _field) when is_binary(value) and byte_size(value) > 0,
    do: {:ok, value}

  defp optional_string(_value, field) do
    invalid("invalid_#{field}", "#{String.capitalize(field)} must be a non-empty string.")
  end

  defp page(params) do
    with {:ok, offset} <- non_negative_integer(value(params, "offset", 0), "offset"),
         {:ok, limit} <- limit(value(params, "limit", @default_limit)) do
      {:ok, offset, limit}
    end
  end

  defp non_negative_integer(value, _field) when is_integer(value) and value >= 0,
    do: {:ok, value}

  defp non_negative_integer(_value, field) do
    invalid("invalid_#{field}", "#{String.capitalize(field)} must be a non-negative integer.")
  end

  defp limit(value) when is_integer(value) and value >= 1 and value <= @max_limit,
    do: {:ok, value}

  defp limit(_value) do
    invalid("invalid_limit", "Limit must be an integer from 1 through #{@max_limit}.")
  end

  defp required_string(params, field) do
    case value(params, field) do
      value when is_binary(value) and byte_size(value) > 0 -> {:ok, value}
      _value -> invalid("invalid_#{field}", "#{String.capitalize(field)} is required.")
    end
  end

  defp filter(items, %{provider: provider, type: type}) do
    Enum.filter(items, fn item ->
      (is_nil(provider) or Atom.to_string(item.provider) == provider) and
        (is_nil(type) or item.type == type)
    end)
  end

  defp filter_results(results, filters) do
    Enum.filter(results, fn %ItemSearchResult{item: item} -> filter([item], filters) != [] end)
  end

  defp summary(%Item{} = item) do
    %{
      "confirmation" => atom_string(item.confirmation),
      "description" => item.description,
      "effect" => atom_string(item.effect),
      "id" => item.id,
      "label" => item.label,
      "provider" => Atom.to_string(item.provider),
      "ref" => item.ref,
      "risk" => atom_string(item.risk),
      "tags" => Enum.map(item.tags, &Atom.to_string/1),
      "type" => Atom.to_string(item.type)
    }
  end

  defp search_summary(%ItemSearchResult{} = result) do
    result.item
    |> summary()
    |> Map.put("matched_fields", Enum.map(result.matched_fields, &to_string/1))
    |> Map.put("score", result.score)
  end

  defp atom_string(nil), do: nil
  defp atom_string(value) when is_atom(value), do: Atom.to_string(value)

  defp value(params, field, default \\ nil) do
    Map.get(params, field, Map.get(params, field_atom(field), default))
  end

  defp field_atom("limit"), do: :limit
  defp field_atom("offset"), do: :offset
  defp field_atom("provider"), do: :provider
  defp field_atom("query"), do: :query
  defp field_atom("ref"), do: :ref
  defp field_atom("type"), do: :type

  defp json_safe(value), do: value |> Jason.encode!() |> Jason.decode!()

  defp invalid(code, message), do: {:error, %{code: code, message: message}}
end
