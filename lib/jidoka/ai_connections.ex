defmodule Jidoka.AIConnections do
  @moduledoc "Discovery and compatibility checks for the first usable chat model."

  alias Jidoka.Credentials

  @local_model_servers [
    %{id: :ollama, name: "Ollama", endpoint: "http://127.0.0.1:11434"},
    %{id: :lmstudio, name: "LM Studio", endpoint: "http://127.0.0.1:1234"}
  ]
  @local_providers [:ollama, :lmstudio, :vllm]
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
  @probe_timeout 10_000

  defmodule Assessment do
    @moduledoc "A display-safe summary of one transient connection scan."

    @enforce_keys [:findings, :models, :recommendation]
    defstruct [:findings, :models, :recommendation]

    @type finding :: %{
            required(:kind) => :provider | :harness | :local_model_server,
            required(:id) => atom(),
            required(:name) => String.t(),
            required(:status) => :configured | :ready | :detected | :unavailable,
            optional(:source) => :environment | :stored,
            optional(:model_count) => non_neg_integer()
          }

    @type model :: %{
            required(:id) => String.t(),
            required(:provider) => String.t(),
            required(:source) => :environment | :stored | :local
          }

    @type recommendation :: %{
            required(:source) => :environment | :stored | :local,
            required(:provider) => String.t(),
            required(:model) => String.t(),
            required(:label) => String.t(),
            required(:reason) => :capable_alias | :provider_preference
          }

    @type t :: %__MODULE__{
            findings: [finding()],
            models: [model()],
            recommendation: recommendation() | nil
          }
  end

  @type harness :: %{
          required(:id) => atom(),
          required(:name) => String.t(),
          required(:installed) => boolean(),
          required(:ready) => boolean(),
          required(:authenticated) => boolean() | :unknown,
          optional(:version) => String.t() | nil
        }

  @type local_llm :: %{
          required(:id) => atom(),
          required(:name) => String.t(),
          required(:ready) => boolean(),
          required(:models) => [String.t()]
        }

  @type scan :: %{required(:harnesses) => [harness()], required(:local_llms) => [local_llm()]}
  @type probe_error :: :incompatible_model | :timeout | :rate_limited | :unavailable

  @callback scan() :: scan()

  @doc "Lists local model servers that Jidoka can detect."
  @spec local_model_servers() :: [map()]
  def local_model_servers, do: @local_model_servers

  @doc "Returns transient detector data. Call assess/2 before showing or saving it."
  @spec scan() :: scan()
  def scan do
    detector().scan()
  end

  @doc "Converts detector data into display-safe findings and one compatible recommendation."
  @spec assess(scan(), keyword()) :: Assessment.t()
  def assess(scan, opts \\ []) do
    models = available_models(opts)

    provider_sources =
      opts
      |> Keyword.get_lazy(:provider_sources, &provider_sources/0)
      |> include_available_provider_sources(models)

    eligible = eligible_models(scan, models, provider_sources)

    %Assessment{
      findings: findings(scan, provider_sources),
      models: Enum.map(eligible, &model_summary(&1, provider_sources)),
      recommendation: recommend(eligible, provider_sources, opts)
    }
  end

  @doc "Returns true only when the scan can select a compatible ReqLLM model."
  @spec usable?(scan(), keyword()) :: boolean()
  def usable?(scan, opts \\ []) do
    not is_nil(assess(scan, opts).recommendation)
  end

  @doc "Checks the required chat contract and runs one bounded live model probe."
  @spec verify(String.t(), keyword()) :: :ok | {:error, probe_error()}
  def verify(model, opts \\ []) when is_binary(model) do
    if compatible?(model, opts) do
      run_probe(model, opts)
    else
      {:error, :incompatible_model}
    end
  end

  @doc "Checks model catalog capabilities and current ReqLLM provider configuration."
  @spec compatible?(String.t(), keyword()) :: boolean()
  def compatible?(model, opts \\ []) when is_binary(model) do
    model in available_models(opts)
  end

  defp available_models(opts) do
    resolver = Keyword.get(opts, :available_models, &ReqLLM.available_models/1)

    resolver.(require: @required_capabilities, prefer: @provider_preference)
    |> Enum.filter(&valid_model_spec?/1)
    |> Enum.uniq()
  end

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

  defp eligible?(model, scan, _provider_sources) do
    case split_model(model) do
      {provider, model_id} when provider in @local_providers ->
        local_model_detected?(scan, provider, model_id)

      {_provider, _model_id} ->
        true
    end
  end

  defp local_model_detected?(scan, provider, model_id) do
    Enum.any?(Map.get(scan, :local_llms, []), fn local ->
      local.id == provider and local.ready == true and model_id in local.models
    end)
  end

  defp recommendation_source(provider, _provider_sources) when provider in @local_providers,
    do: :local

  defp recommendation_source(provider, provider_sources) do
    Map.get(provider_sources, provider, :environment)
  end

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

  defp provider_sources do
    Credentials.statuses()
    |> Enum.reduce(%{}, fn provider, sources ->
      if provider.source in [:environment, :stored],
        do: Map.put(sources, provider.id, provider.source),
        else: sources
    end)
  end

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

  defp fetch_alias(aliases, key) when is_map(aliases) do
    Map.get(aliases, key) || Map.get(aliases, Atom.to_string(key))
  end

  defp fetch_alias(aliases, key) when is_list(aliases), do: Keyword.get(aliases, key)
  defp fetch_alias(_aliases, _key), do: nil

  defp run_probe(model, opts) do
    probe = Keyword.get(opts, :probe, &default_probe/1)
    timeout = Keyword.get(opts, :probe_timeout, @probe_timeout)
    task = Task.async(fn -> safe_probe(probe, model) end)

    case Task.yield(task, timeout) do
      {:ok, result} ->
        normalize_probe_result(result)

      nil ->
        Task.shutdown(task, :brutal_kill)
        {:error, :timeout}
    end
  end

  defp safe_probe(probe, model) do
    probe.(model)
  rescue
    _exception -> {:error, :unavailable}
  catch
    _kind, _reason -> {:error, :unavailable}
  end

  defp default_probe(model) do
    ReqLLM.generate_text(model, "Reply with OK.", max_tokens: 2)
  end

  defp normalize_probe_result(:ok), do: :ok
  defp normalize_probe_result({:ok, _response}), do: :ok

  defp normalize_probe_result({:error, %ReqLLM.Error.API.Request{status: 429}}),
    do: {:error, :rate_limited}

  defp normalize_probe_result({:error, %{status: 429}}), do: {:error, :rate_limited}
  defp normalize_probe_result({:error, :rate_limited}), do: {:error, :rate_limited}
  defp normalize_probe_result({:error, :timeout}), do: {:error, :timeout}
  defp normalize_probe_result(_result), do: {:error, :unavailable}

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

  defp detector do
    Application.get_env(:jidoka, :ai_connection_detector, Jidoka.AIConnections.Detector)
  end
end
