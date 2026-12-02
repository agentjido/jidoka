defmodule Jidoka.Inference.Assessor do
  @moduledoc false

  alias Jidoka.Inference.{Assessment, Catalog, Configuration, Credentials, Harness, Scanner}

  @preferred_providers ["anthropic", "openai", "google"]

  @doc "Summarizes discovered providers and models and recommends a model when available."
  @spec assess(Scanner.scan(), keyword()) :: Assessment.t()
  def assess(scan, opts) do
    local_llms = Map.get(scan, :local_llms, [])
    local_servers = Scanner.inventory(local_llms)
    harnesses = Map.get(scan, :harnesses, [])
    candidates = Catalog.candidates(local_servers, harnesses, opts)
    checked = MapSet.new(local_llms, & &1.id)

    provider_sources =
      opts
      |> Keyword.get_lazy(:provider_sources, &Credentials.configured_sources/0)
      |> include_available_provider_sources(candidates)

    models = Enum.map(candidates, &model_summary(&1, provider_sources))
    models = Enum.filter(models, Keyword.get(opts, :model_filter, fn _model -> true end))

    %Assessment{
      local_servers: local_servers,
      findings:
        provider_findings(provider_sources) ++
          harness_findings(harnesses) ++
          local_findings(local_servers, checked),
      models: models,
      recommendation: recommend(models, opts)
    }
  end

  defp recommend([], _opts), do: nil

  defp recommend(models, opts) do
    configured_models =
      case Configuration.list(opts) do
        {:ok, aliases} -> aliases |> Map.values() |> MapSet.new()
        {:error, _reason} -> MapSet.new()
      end

    preferred = Enum.find(models, &MapSet.member?(configured_models, &1.id))
    {model, reason} = if(preferred, do: {preferred, :configured_alias}, else: default(models))

    %{source: model.source, provider: model.provider, model: model.id, reason: reason}
  end

  # The default comes from the first group that has a model: a provider key
  # that the owner saved, a preferred hosted provider, a local model server,
  # a coding-agent CLI, and then any other provider. A group gives its
  # newest model that can call tools.
  defp default(models) do
    groups = [
      {:saved_key, &(&1.source == :stored)},
      {:preferred_provider, &(&1.source == :environment and &1.provider in @preferred_providers)},
      {:local_server, &(&1.source == :local)},
      {:agent_cli, &(&1.source == :harness)}
    ]

    Enum.find_value(groups, {List.first(models), :catalog_order}, fn {reason, member?} ->
      case models |> Enum.filter(member?) |> newest() do
        nil -> nil
        model -> {model, reason}
      end
    end)
  end

  defp newest([]), do: nil

  defp newest(models) do
    models
    |> Enum.with_index()
    |> Enum.min_by(fn {model, index} ->
      {provider_rank(model.provider), not tools?(model), descending(model[:released]), index}
    end)
    |> elem(0)
  end

  defp provider_rank(provider),
    do: Enum.find_index(@preferred_providers, &(&1 == provider)) || length(@preferred_providers)

  defp tools?(%{capabilities: %{tools: %{enabled: false}}}), do: false
  defp tools?(_model), do: true

  # A later date sorts first. A model without a date sorts after dated models.
  defp descending(date) when is_binary(date),
    do: {0, date |> String.to_charlist() |> Enum.map(&(-&1))}

  defp descending(_date), do: {1, []}

  defp model_summary({{provider, _model} = reference, metadata}, provider_sources) do
    Map.merge(metadata, %{
      id: LLMDB.format(reference),
      provider: Atom.to_string(provider),
      provider_name: Catalog.provider_name(provider),
      source: recommendation_source(provider, provider_sources)
    })
  end

  defp recommendation_source(provider, provider_sources) do
    cond do
      Scanner.local_provider?(provider) -> :local
      Harness.provider?(provider) -> :harness
      true -> Map.get(provider_sources, provider, :environment)
    end
  end

  defp provider_findings(provider_sources) do
    provider_sources
    |> Enum.filter(fn {provider, source} ->
      source in [:environment, :stored] and not Scanner.local_provider?(provider)
    end)
    |> Enum.map(fn {provider, source} ->
      %{
        kind: :provider,
        id: provider,
        name: Catalog.provider_name(provider),
        status: :configured,
        source: source
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp harness_findings(harnesses) do
    harnesses
    |> Enum.filter(&(is_atom(&1.id) and &1.installed == true))
    |> Enum.map(fn harness ->
      %{
        kind: :harness,
        id: harness.id,
        name: humanize(harness.id),
        status: if(harness.ready == true, do: :ready, else: :detected)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp local_findings(local_servers, checked) do
    local_servers
    |> Enum.filter(&MapSet.member?(checked, &1.id))
    |> Enum.map(fn local ->
      %{
        kind: :local_model_server,
        id: local.id,
        name: local.name,
        status: if(local.ready, do: :ready, else: :unavailable),
        model_count: length(local.models)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp include_available_provider_sources(provider_sources, models) do
    Enum.reduce(models, provider_sources, fn {{provider, _model}, _capabilities}, sources ->
      if Scanner.local_provider?(provider) or Harness.provider?(provider),
        do: sources,
        else: Map.put_new(sources, provider, :environment)
    end)
  end

  defp humanize(id) do
    id
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end
end
