defmodule Jidoka.Inference.Assessor do
  @moduledoc false

  alias Jidoka.Inference.{Assessment, Catalog, Configuration, Credentials, Scanner}

  @doc "Summarizes discovered providers and models and recommends a model when available."
  @spec assess(Scanner.scan(), keyword()) :: Assessment.t()
  def assess(scan, opts) do
    local_llms = Map.get(scan, :local_llms, [])
    local_servers = Scanner.inventory(local_llms)
    candidates = Catalog.candidates(local_servers, opts)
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
          harness_findings(Map.get(scan, :harnesses, [])) ++
          local_findings(local_servers, checked),
      models: models,
      recommendation: recommend(models, opts)
    }
  end

  defp recommend([], _opts), do: nil

  defp recommend([first | _rest] = models, opts) do
    configured_models =
      case Configuration.list(opts) do
        {:ok, aliases} -> aliases |> Map.values() |> MapSet.new()
        {:error, _reason} -> MapSet.new()
      end

    preferred = Enum.find(models, &MapSet.member?(configured_models, &1.id))
    model = preferred || first

    %{
      source: model.source,
      provider: model.provider,
      model: model.id,
      reason: if(preferred, do: :configured_alias, else: :catalog_order)
    }
  end

  defp model_summary({{provider, _model} = reference, metadata}, provider_sources) do
    Map.merge(metadata, %{
      id: LLMDB.format(reference),
      provider: Atom.to_string(provider),
      provider_name: Catalog.provider_name(provider),
      source: recommendation_source(provider, provider_sources)
    })
  end

  defp recommendation_source(provider, provider_sources) do
    if Scanner.local_provider?(provider),
      do: :local,
      else: Map.get(provider_sources, provider, :environment)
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
      if Scanner.local_provider?(provider),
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
