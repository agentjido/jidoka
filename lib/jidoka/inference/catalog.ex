defmodule Jidoka.Inference.Catalog do
  @moduledoc false

  alias Jidoka.Inference.{Credentials, Harness, Scanner}

  @doc "Lists the models for a provider."
  @spec available_models(keyword()) :: [String.t()]
  def available_models(opts \\ []) do
    Enum.map(available_references(opts), &LLMDB.format/1)
  end

  @doc "Selects candidate models for discovery."
  def candidates(servers, harnesses, opts) do
    installed =
      for %{id: provider, ready: true, models: models} <- servers,
          model <- models,
          do: {provider, model}

    catalog = available_references(opts)

    available =
      Enum.filter(catalog, fn {provider, _model} = reference ->
        not Harness.provider?(provider) and
          (not Scanner.local_provider?(provider) or reference in installed)
      end)

    unlisted = installed -- catalog
    inspected = Scanner.inspect_models(unlisted, opts)

    Enum.map(available ++ unlisted ++ Harness.references(harnesses), fn reference ->
      {reference, model_metadata(reference, inspected)}
    end)
  end

  defp model_metadata(reference, inspected) do
    {capabilities, execution, released} =
      case LLMDB.model(reference) do
        {:ok, model} -> {model.capabilities || %{}, model.execution || %{}, model.release_date}
        {:error, _reason} -> {%{}, %{}, nil}
      end

    %{
      released: released,
      capabilities: Map.get(inspected, reference, capabilities),
      execution: Map.new(execution, fn {operation, spec} -> {operation, spec[:supported]} end)
    }
  end

  @doc "Gets the display name of a provider."
  def provider_name(id) when is_atom(id) do
    case LLMDB.provider(id) do
      {:ok, %{name: name}} when is_binary(name) -> name
      _other -> humanize(id)
    end
  end

  @doc "Lists the supported gateway providers."
  def gateway_providers do
    for %{id: id, catalog_only: false, runtime: %{auth: %{type: "bearer", env: [_ | _] = env}}} <-
          LLMDB.providers(),
        not match?({:ok, _module}, ReqLLM.provider(id)),
        models = gateway_models(id),
        models != [],
        do: {id, env, models}
  end

  defp gateway_models(id) do
    Enum.filter(LLMDB.models(id), &ReqLLM.ProviderDispatch.executable?/1)
  end

  defp humanize(id) do
    id
    |> Atom.to_string()
    |> String.split("_", trim: true)
    |> Enum.map_join(" ", &String.capitalize/1)
  end

  defp available_references(opts) do
    resolver = Keyword.get(opts, :available_models, &configured_models/1)
    models = resolver.([])

    references =
      for model <- models,
          is_binary(model),
          {:ok, reference} <- [LLMDB.parse(model)],
          do: reference

    Enum.uniq(references)
  end

  defp configured_models(opts) do
    sources = Credentials.configured_sources()

    gateway_specs =
      for {id, _env, models} <- gateway_providers(),
          Map.has_key?(sources, id),
          model <- models,
          do: LLMDB.format({id, model.id})

    ReqLLM.available_models(opts) ++ gateway_specs
  end
end
