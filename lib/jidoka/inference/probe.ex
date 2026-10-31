defmodule Jidoka.Inference.Probe do
  @moduledoc false

  alias Jidoka.Inference.{Catalog, Executor}

  @probe_timeout 10_000
  @type error :: :incompatible_model | :timeout | :rate_limited | :unavailable

  @spec verify(String.t(), keyword()) :: :ok | {:error, error()}
  def verify(model, opts \\ []) when is_binary(model) do
    if compatible?(model, opts), do: run_probe(model, opts), else: {:error, :incompatible_model}
  end

  @spec compatible?(String.t(), keyword()) :: boolean()
  def compatible?(model, opts \\ []) when is_binary(model),
    do: model in Catalog.available_models(opts)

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

  defp default_probe(model), do: Executor.generate_text(model, "Reply with OK.", max_tokens: 2)

  defp normalize_probe_result(:ok), do: :ok
  defp normalize_probe_result({:ok, _response}), do: :ok

  defp normalize_probe_result({:error, %ReqLLM.Error.API.Request{status: 429}}),
    do: {:error, :rate_limited}

  defp normalize_probe_result({:error, %{status: 429}}), do: {:error, :rate_limited}
  defp normalize_probe_result({:error, :rate_limited}), do: {:error, :rate_limited}
  defp normalize_probe_result({:error, :timeout}), do: {:error, :timeout}
  defp normalize_probe_result(_result), do: {:error, :unavailable}
end
