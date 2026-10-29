defmodule Jidoka.Inference.Detector do
  @moduledoc false

  @behaviour Jidoka.Inference.Scanner

  @local_llms [
    %{
      id: :ollama,
      name: "Ollama",
      url: "http://127.0.0.1:11434/api/tags",
      list: "models",
      id_key: "name"
    },
    %{
      id: :lmstudio,
      name: "LM Studio",
      url: "http://127.0.0.1:1234/v1/models",
      list: "data",
      id_key: "id"
    },
    %{id: :vllm, name: "vLLM", url: "http://127.0.0.1:8000/v1/models", list: "data", id_key: "id"}
  ]

  @impl true
  def scan, do: scan([])

  @doc false
  @spec scan(keyword()) :: Jidoka.Inference.Scanner.scan()
  def scan(opts) when is_list(opts) do
    [
      harnesses: fn -> safely_detect(fn -> detect_harnesses(opts) end) end,
      local_llms: fn -> safely_detect(fn -> detect_local_llms(opts) end) end
    ]
    |> Task.async_stream(fn {key, detector} -> {key, detector.()} end,
      ordered: false,
      timeout: 20_000,
      on_timeout: :kill_task
    )
    |> Enum.reduce(%{harnesses: [], local_llms: []}, fn
      {:ok, {key, value}}, result -> Map.put(result, key, value)
      _error, result -> result
    end)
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
      {:ok, harness} -> [harness]
      _error -> []
    end)
    |> Enum.filter(& &1.installed)
    |> Enum.sort_by(& &1.name)
  end

  defp harness_status(spec, status) do
    case status.(spec.provider) do
      {:ok, status} ->
        %{
          id: spec.provider,
          name: spec.name,
          installed: status.installed,
          ready: status.smoke_ready,
          authenticated: status.authenticated,
          version: status.version
        }

      {:error, _reason} ->
        unavailable_harness(spec)
    end
  rescue
    _exception -> unavailable_harness(spec)
  end

  defp unavailable_harness(spec) do
    %{
      id: spec.provider,
      name: spec.name,
      installed: false,
      ready: false,
      authenticated: :unknown,
      version: nil
    }
  end

  defp detect_local_llms(opts) do
    local_llms = Keyword.get(opts, :local_llms, @local_llms)
    http_get = Keyword.get(opts, :http_get, &Req.get/2)

    statuses =
      Task.async_stream(local_llms, &local_llm_status(&1, http_get),
        ordered: true,
        timeout: 1_500,
        on_timeout: :kill_task
      )

    local_llms
    |> Enum.zip(statuses)
    |> Enum.map(fn
      {_local_llm, {:ok, status}} -> status
      {local_llm, _error} -> unavailable_local_llm(local_llm)
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp unavailable_local_llm(local_llm) do
    %{id: local_llm.id, name: local_llm.name, ready: false, models: []}
  end

  defp local_llm_status(local_llm, http_get) do
    request_options = [
      retry: false,
      receive_timeout: 750,
      connect_options: [timeout: 500]
    ]

    case http_get.(local_llm.url, request_options) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        models = models(body, local_llm.list, local_llm.id_key)
        %{id: local_llm.id, name: local_llm.name, ready: models != [], models: models}

      _error ->
        unavailable_local_llm(local_llm)
    end
  rescue
    _exception -> unavailable_local_llm(local_llm)
  end

  defp models(body, list_key, id_key) when is_map(body) do
    body
    |> Map.get(list_key, [])
    |> Enum.flat_map(fn
      %{^id_key => id} when is_binary(id) -> [id]
      _model -> []
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp models(_body, _list_key, _id_key), do: []
end
