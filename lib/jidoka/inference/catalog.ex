defmodule Jidoka.Inference.Catalog do
  @moduledoc false

  alias Jidoka.Inference.Credentials

  @provider_preference [
    :anthropic,
    :openai,
    :google,
    :openrouter,
    :groq,
    :deepseek,
    :ollama,
    :lmstudio,
    :vllm
  ]
  @required_capabilities [
    chat: true,
    tools: true,
    streaming_text: true,
    streaming_tool_calls: true
  ]

  @type model :: %{
          required(:id) => String.t(),
          required(:provider) => String.t(),
          required(:name) => String.t(),
          required(:capabilities) => map() | nil,
          required(:connected?) => boolean(),
          required(:configured?) => boolean(),
          required(:available?) => boolean()
        }

  @spec models(keyword()) :: [model()]
  def models(opts \\ []) do
    connected = MapSet.new(connected_models(opts))
    configured = Jidoka.Inference.Configuration.models(opts) |> Map.values() |> MapSet.new()
    available = MapSet.new(available_models(opts))
    resolver = Keyword.get(opts, :catalog_models, &LLMDB.models/0)

    resolver.()
    |> Enum.flat_map(&catalog_model(&1, connected, configured, available))
    |> Enum.sort_by(&{&1.provider, &1.name, &1.id})
  end

  @spec connected_models(keyword()) :: [String.t()]
  def connected_models(opts \\ []) do
    resolver = Keyword.get(opts, :connected_models, &ReqLLM.available_models/1)
    resolver.([]) |> valid_model_specs()
  end

  @spec available_models(keyword()) :: [String.t()]
  def available_models(opts \\ []) do
    resolver = Keyword.get(opts, :available_models, &ReqLLM.available_models/1)

    resolver.(require: @required_capabilities, prefer: @provider_preference)
    |> valid_model_specs()
  end

  @spec configured_providers() :: [map()]
  def configured_providers do
    Credentials.statuses()
    |> Enum.filter(&(&1.source in [:environment, :stored]))
  end

  defp catalog_model(%{id: id, provider: provider} = model, connected, configured, available)
       when is_binary(id) and is_atom(provider) do
    spec = LLMDB.format({provider, id})

    [
      %{
        id: spec,
        provider: Atom.to_string(provider),
        name: Map.get(model, :name) || id,
        capabilities: Map.get(model, :capabilities),
        connected?: MapSet.member?(connected, spec),
        configured?: MapSet.member?(configured, spec),
        available?: MapSet.member?(available, spec)
      }
    ]
  end

  defp catalog_model(_model, _connected, _configured, _available), do: []

  defp valid_model_specs(models) do
    models
    |> Enum.filter(&valid_model_spec?/1)
    |> Enum.uniq()
  end

  defp valid_model_spec?(model) when is_binary(model) do
    match?({_provider, model_id} when model_id != "", split_model(model))
  end

  defp valid_model_spec?(_model), do: false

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
end
