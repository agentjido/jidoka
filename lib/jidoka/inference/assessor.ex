defmodule Jidoka.Inference.Assessor do
  @moduledoc false

  alias Jidoka.Inference.{Assessment, Catalog}

  @local_providers [:ollama, :lmstudio, :vllm]

  @spec assess(Jidoka.Inference.Scanner.scan(), keyword()) :: Assessment.t()
  def assess(scan, opts \\ []) do
    available_models = Catalog.available_models(opts)

    provider_sources =
      opts
      |> Keyword.get_lazy(:provider_sources, &provider_sources/0)
      |> include_available_provider_sources(available_models)

    eligible = eligible_models(scan, available_models, provider_sources)

    choices =
      eligible
      |> Enum.map(&model_summary(&1, provider_sources))
      |> Kernel.++(local_model_choices(scan))
      |> Enum.uniq_by(& &1.id)

    %Assessment{
      findings: findings(scan, provider_sources),
      models: choices,
      recommendation: recommend(eligible, provider_sources, opts)
    }
  end

  @spec usable?(Jidoka.Inference.Scanner.scan(), keyword()) :: boolean()
  def usable?(scan, opts \\ []), do: not is_nil(assess(scan, opts).recommendation)

  defp recommend(eligible, provider_sources, opts) do
    capable = opts |> model_aliases() |> fetch_alias(:capable)
    model = if capable in eligible, do: capable, else: List.first(eligible)

    if model do
      {provider, _model_id} = split_model(model)

      %{
        source: recommendation_source(provider, provider_sources),
        provider: Atom.to_string(provider),
        model: model,
        label: "Recommended",
        reason: if(model == capable, do: :capable_alias, else: :provider_preference)
      }
    end
  end

  defp eligible_models(scan, models, provider_sources) do
    Enum.filter(models, &eligible?(&1, scan, provider_sources))
  end

  defp model_summary(model, provider_sources) do
    {provider, _model_id} = split_model(model)

    %{
      id: model,
      provider: Atom.to_string(provider),
      source: recommendation_source(provider, provider_sources)
    }
  end

  defp local_model_choices(scan) do
    scan
    |> Map.get(:local_llms, [])
    |> Enum.flat_map(fn
      %{id: provider, ready: true, models: models}
      when provider in @local_providers and is_list(models) ->
        Enum.flat_map(models, &local_model_choice(provider, &1))

      _local ->
        []
    end)
  end

  defp local_model_choice(provider, model) when is_binary(model) do
    model = String.trim(model)

    if safe_local_model_id?(model) do
      provider = Atom.to_string(provider)

      id =
        if String.starts_with?(model, provider <> ":"),
          do: model,
          else: provider <> ":" <> model

      [%{id: id, provider: provider, source: :local}]
    else
      []
    end
  end

  defp local_model_choice(_provider, _model), do: []

  defp safe_local_model_id?(model) do
    byte_size(model) in 1..255 and String.valid?(model) and
      Regex.match?(~r/\A[[:alnum:]][[:alnum:]._:\/+-]*\z/u, model)
  end

  defp eligible?(model, scan, _provider_sources) do
    case split_model(model) do
      {provider, model_id} when provider in @local_providers ->
        Enum.any?(Map.get(scan, :local_llms, []), fn local ->
          local.id == provider and local.ready == true and model_id in local.models
        end)

      {_provider, _model_id} ->
        true
    end
  end

  defp recommendation_source(provider, _provider_sources) when provider in @local_providers,
    do: :local

  defp recommendation_source(provider, provider_sources),
    do: Map.get(provider_sources, provider, :environment)

  defp findings(scan, provider_sources) do
    provider_findings(provider_sources) ++
      harness_findings(Map.get(scan, :harnesses, [])) ++
      local_findings(Map.get(scan, :local_llms, []))
  end

  defp provider_findings(provider_sources) do
    provider_sources
    |> Enum.filter(fn {_provider, source} -> source in [:environment, :stored] end)
    |> Enum.map(fn {provider, source} ->
      %{
        kind: :provider,
        id: provider,
        name: provider_name(provider),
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

  defp local_findings(local_llms) do
    local_llms
    |> Enum.filter(&is_atom(&1.id))
    |> Enum.map(fn local ->
      models = if is_list(local.models), do: local.models, else: []

      %{
        kind: :local_model_server,
        id: local.id,
        name: local_server_name(local.id),
        status: if(local.ready == true, do: :ready, else: :unavailable),
        model_count: length(models)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp provider_sources, do: Map.new(Catalog.configured_providers(), &{&1.id, &1.source})

  defp include_available_provider_sources(provider_sources, models) do
    Enum.reduce(models, provider_sources, fn model, sources ->
      case split_model(model) do
        {provider, _model_id} when provider not in @local_providers ->
          Map.put_new(sources, provider, :environment)

        _local_or_invalid ->
          sources
      end
    end)
  end

  defp model_aliases(opts) do
    Keyword.get_lazy(opts, :model_aliases, fn ->
      Application.get_env(:jido_ai, :model_aliases, %{})
    end)
  end

  defp fetch_alias(aliases, key) when is_map(aliases),
    do: Map.get(aliases, key) || Map.get(aliases, Atom.to_string(key))

  defp fetch_alias(aliases, key) when is_list(aliases), do: Keyword.get(aliases, key)
  defp fetch_alias(_aliases, _key), do: nil

  defp split_model(model) do
    case String.split(model, ":", parts: 2) do
      [provider, model_id] when provider != "" and model_id != "" ->
        try do
          {String.to_existing_atom(provider), model_id}
        rescue
          ArgumentError -> {:unknown, ""}
        end

      _other ->
        {:unknown, ""}
    end
  end

  defp local_server_name(:ollama), do: "Ollama"
  defp local_server_name(:lmstudio), do: "LM Studio"
  defp local_server_name(:vllm), do: "vLLM"
  defp local_server_name(id), do: humanize(id)

  defp provider_name(:openai), do: "OpenAI"
  defp provider_name(:openrouter), do: "OpenRouter"
  defp provider_name(:xai), do: "xAI"
  defp provider_name(provider), do: humanize(provider)

  defp humanize(id) do
    id
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end
end
