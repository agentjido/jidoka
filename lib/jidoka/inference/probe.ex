defmodule Jidoka.Inference.Probe do
  @moduledoc false

  alias Jidoka.Inference.{Client, Harness}

  @probe_timeout 10_000
  @harness_probe_timeout 90_000
  @type error :: :incompatible_model | :timeout | :rate_limited | :unavailable

  @doc "Checks whether the selected model responds to a test request."
  @spec verify(String.t(), keyword()) :: :ok | {:error, error()}
  def verify(model, opts) when is_binary(model) do
    case ReqLLM.model(model) do
      {:ok, resolved_model} -> run_probe(model, resolved_model, opts)
      {:error, _reason} -> {:error, :incompatible_model}
    end
  end

  defp run_probe(model, resolved_model, opts) do
    probe = Keyword.get(opts, :probe, fn _model -> default_probe(resolved_model) end)
    default = if(Harness.model?(model), do: @harness_probe_timeout, else: @probe_timeout)
    timeout = Keyword.get(opts, :probe_timeout, default)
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

  defp default_probe(model), do: Client.generate_text(model, "Reply with OK.", max_tokens: 2)

  defp normalize_probe_result(:ok), do: :ok
  defp normalize_probe_result({:ok, %ReqLLM.StreamResponse{}}), do: :ok
  defp normalize_probe_result({:ok, _response}), do: :ok

  defp normalize_probe_result({:error, %{status: 429}}), do: {:error, :rate_limited}
  defp normalize_probe_result({:error, :rate_limited}), do: {:error, :rate_limited}
  defp normalize_probe_result({:error, %ReqLLM.Error.API.Timeout{}}), do: {:error, :timeout}
  defp normalize_probe_result({:error, :timeout}), do: {:error, :timeout}
  defp normalize_probe_result(_result), do: {:error, :unavailable}
end
