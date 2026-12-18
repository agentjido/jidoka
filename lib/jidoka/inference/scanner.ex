defmodule Jidoka.Inference.Scanner do
  @moduledoc false

  alias Jidoka.Inference.Credentials
  alias ReqLLM.Provider.Options

  @servers [
    {:ollama, "Ollama", "models", "name"},
    {:lmstudio, "LM Studio", "data", "id"},
    {:vllm, "vLLM", "data", "id"}
  ]
  @local_providers Enum.map(@servers, &elem(&1, 0))

  @type harness :: %{
          required(:id) => atom(),
          required(:name) => String.t(),
          required(:installed) => boolean(),
          required(:ready) => boolean()
        }

  @type local_llm :: %{
          required(:id) => atom(),
          required(:ready) => boolean(),
          required(:models) => [String.t()]
        }

  @type scan :: %{required(:harnesses) => [harness()], required(:local_llms) => [local_llm()]}

  @type mode :: :connections | :local
  @callback scan(mode()) :: scan()

  @doc "Scans the selected inference providers."
  @spec scan(mode(), keyword()) :: scan()
  def scan(mode, opts \\ [])

  def scan(:local, opts) do
    %{harnesses: [], local_llms: safely_detect(fn -> detect_local_llms(opts) end)}
  end

  def scan(:connections, opts) do
    [harnesses: &detect_harnesses/1, local_llms: &detect_local_llms/1]
    |> Task.async_stream(fn {key, detect} -> {key, safely_detect(fn -> detect.(opts) end)} end,
      ordered: false,
      timeout: 20_000,
      on_timeout: :kill_task
    )
    |> Enum.reduce(%{harnesses: [], local_llms: []}, fn
      {:ok, {key, value}}, result -> Map.put(result, key, value)
      _error, result -> result
    end)
  end

  @doc "Checks whether discovery uses a local provider."
  def local_provider?(id), do: id in @local_providers

  @doc "Lists discovered provider and model information."
  def inventory(detected) do
    by_id = Map.new(detected, &{&1.id, &1})

    for {id, name, _list, _id_key} <- @servers do
      status = Map.get(by_id, id, %{})
      models = normalize_tags(status[:models])
      uri = server_uri(id)

      display = %{
        uri
        | authority: nil,
          userinfo: nil,
          path: String.replace_suffix(uri.path, "/v1", "")
      }

      %{
        id: id,
        name: name,
        endpoint: URI.to_string(display),
        ready: status[:ready] == true and models != [],
        models: models
      }
    end
  end

  @doc "Reads the discovery result for the selected provider."
  def inspect_models(references, opts) do
    references
    |> Enum.filter(&match?({:ollama, _id}, &1))
    |> Task.async_stream(&inspect_model(&1, opts), timeout: 3_000, on_timeout: :kill_task)
    |> Enum.reduce(%{}, fn
      {:ok, {reference, capabilities}}, models -> Map.put(models, reference, capabilities)
      _error, models -> models
    end)
  end

  defp inspect_model({:ollama, tag} = reference, opts) do
    case ollama_show(tag, opts) do
      {:ok, %{status: 200, body: %{"capabilities" => capabilities}}} when is_list(capabilities) ->
        {reference,
         %{chat: "completion" in capabilities, tools: %{enabled: "tools" in capabilities}}}

      _other ->
        nil
    end
  rescue
    _error -> nil
  end

  defp ollama_show(tag, opts) do
    post = Keyword.get(opts, :http_post, &Req.post/2)

    post.(ollama_url("/api/show"),
      json: %{model: tag},
      retry: false,
      receive_timeout: 2_000,
      connect_options: [timeout: 500]
    )
  end

  defp safely_detect(detector) do
    detector.()
  rescue
    _exception -> []
  catch
    _kind, _reason -> []
  end

  defp detect_harnesses(opts) do
    specs = Keyword.get_lazy(opts, :harness_specs, &Jido.Harness.providers/0)
    status = Keyword.get(opts, :harness_status, &Jido.Harness.status/1)

    specs
    |> Task.async_stream(&harness_status(&1, status),
      ordered: false,
      timeout: 17_000,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, %{installed: true} = harness} -> [harness]
      _error -> []
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp harness_status(spec, status) do
    case status.(spec.provider) do
      {:ok, status} ->
        %{
          id: spec.provider,
          name: spec.name,
          installed: status.installed,
          ready: status.smoke_ready
        }

      {:error, _reason} ->
        nil
    end
  rescue
    _exception -> nil
  end

  defp detect_local_llms(opts) do
    local_llms = Keyword.get_lazy(opts, :local_llms, &local_specs/0)
    http_get = Keyword.get(opts, :http_get, &Req.get/2)

    local_llms
    |> Task.async_stream(&local_llm_status(&1, http_get),
      ordered: true,
      timeout: 1_500,
      on_timeout: :kill_task,
      zip_input_on_exit: true
    )
    |> Enum.map(fn
      {:ok, status} -> status
      {:exit, {local_llm, _reason}} -> unavailable_local_llm(local_llm)
    end)
  end

  defp unavailable_local_llm(local_llm) do
    %{id: local_llm.id, ready: false, models: []}
  end

  defp local_llm_status(local_llm, http_get) do
    request_options = [
      retry: false,
      redirect: false,
      receive_timeout: 750,
      connect_options: [timeout: 500]
    ]

    request_options =
      with true <- local_provider?(local_llm.id),
           key when is_binary(key) and key != "" <- Credentials.discovery_key(local_llm.id) do
        Keyword.put(request_options, :auth, {:bearer, key})
      else
        _other -> request_options
      end

    case http_get.(local_llm.url, request_options) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        models = models(body, local_llm.list, local_llm.id_key)
        %{id: local_llm.id, ready: models != [], models: models}

      _error ->
        unavailable_local_llm(local_llm)
    end
  rescue
    _exception -> unavailable_local_llm(local_llm)
  end

  defp models(body, list_key, id_key) do
    case body do
      %{^list_key => entries} when is_list(entries) ->
        ids = for %{^id_key => id} <- entries, is_binary(id), do: id
        Enum.sort(ids)

      _other ->
        []
    end
  end

  defp normalize_tags(tags) when is_list(tags) do
    tags
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&valid_tag?/1)
    |> Enum.uniq()
  end

  defp normalize_tags(_tags), do: []

  defp valid_tag?(tag) do
    byte_size(tag) in 1..255 and String.valid?(tag) and
      Regex.match?(~r/\A[[:alnum:]][[:alnum:]._:@\/+-]*\z/u, tag)
  end

  defp local_specs do
    for {id, _name, list, id_key} <- @servers do
      %{id: id, url: models_url(id), list: list, id_key: id_key}
    end
  end

  defp models_url(:ollama), do: ollama_url("/api/tags")

  defp models_url(id) do
    uri = server_uri(id)
    URI.to_string(%{uri | path: uri.path <> "/models"})
  end

  defp ollama_url(path) do
    uri = server_uri(:ollama)
    URI.to_string(%{uri | path: String.replace_suffix(uri.path, "/v1", "") <> path})
  end

  defp server_uri(id) do
    {:ok, provider} = ReqLLM.provider(id)
    model = %LLMDB.Model{id: "", provider: id}
    uri = provider |> Options.effective_base_url(model, []) |> URI.parse()
    %{uri | path: String.trim_trailing(uri.path || "", "/"), query: nil, fragment: nil}
  end
end
