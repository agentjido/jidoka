defmodule Jidoka.AIConnections.Detector do
  @moduledoc false

  @behaviour Jidoka.AIConnections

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
  def scan do
    [harnesses: &detect_harnesses/0, local_llms: &detect_local_llms/0]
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

  defp detect_harnesses do
    Jido.Harness.providers()
    |> Task.async_stream(&harness_status/1,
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

  defp harness_status(spec) do
    case Jido.Harness.status(spec.provider) do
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
        %{
          id: spec.provider,
          name: spec.name,
          installed: false,
          ready: false,
          authenticated: :unknown,
          version: nil
        }
    end
  rescue
    _exception ->
      %{
        id: spec.provider,
        name: spec.name,
        installed: false,
        ready: false,
        authenticated: :unknown,
        version: nil
      }
  end

  defp detect_local_llms do
    statuses =
      Task.async_stream(@local_llms, &local_llm_status/1,
        ordered: true,
        timeout: 1_500,
        on_timeout: :kill_task
      )

    @local_llms
    |> Enum.zip(statuses)
    |> Enum.map(fn
      {_local_llm, {:ok, status}} -> status
      {local_llm, _error} -> unavailable_local_llm(local_llm)
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp unavailable_local_llm(local_llm) do
    %{
      id: local_llm.id,
      name: local_llm.name,
      ready: false,
      models: []
    }
  end

  defp local_llm_status(local_llm) do
    case Req.get(local_llm.url,
           retry: false,
           receive_timeout: 750,
           connect_options: [timeout: 500]
         ) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        models = models(body, local_llm.list, local_llm.id_key)

        %{
          id: local_llm.id,
          name: local_llm.name,
          ready: models != [],
          models: models
        }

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
