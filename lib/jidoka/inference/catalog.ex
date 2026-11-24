defmodule Jidoka.Inference.Catalog do
  @moduledoc false

  alias Jidoka.Inference.Scanner

  @spec available_models(keyword()) :: [String.t()]
  def available_models(opts \\ []) do
    Enum.map(available_references(opts), &LLMDB.format/1)
  end

  def candidates(servers, opts) do
    installed =
      for %{id: provider, ready: true, models: models} <- servers,
          model <- models,
          do: {provider, model}

    catalog = available_references(opts)

    available =
      Enum.filter(catalog, fn {provider, _model} = reference ->
        not Scanner.local_provider?(provider) or reference in installed
      end)

    unlisted = installed -- catalog
    inspected = Scanner.inspect_models(unlisted, opts)

    Enum.map(available ++ unlisted, fn reference ->
      {reference, model_metadata(reference, inspected)}
    end)
  end

  defp model_metadata(reference, inspected) do
    {capabilities, execution} =
      case LLMDB.model(reference) do
        {:ok, model} -> {model.capabilities || %{}, model.execution || %{}}
        {:error, _reason} -> {%{}, %{}}
      end

    %{
      capabilities: Map.get(inspected, reference, capabilities),
      execution: Map.new(execution, fn {operation, spec} -> {operation, spec[:supported]} end)
    }
  end

  def provider_name(id) when is_atom(id) do
    case LLMDB.provider(id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _other -> humanize(id)
    end
  end

  defp humanize(id) do
    id
    |> Atom.to_string()
    |> String.split("_", trim: true)
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp available_references(opts) do
    resolver = Keyword.get(opts, :available_models, &ReqLLM.available_models/1)
    models = resolver.([])

    references =
      for model <- models,
          is_binary(model),
          {:ok, reference} <- [LLMDB.parse(model)],
          do: reference

    Enum.uniq(references)
  end
end
