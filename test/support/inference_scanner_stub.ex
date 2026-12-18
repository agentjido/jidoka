defmodule JidokaTest.InferenceScannerStub do
  @moduledoc false
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Jidoka.Inference.Scanner

  def setup(%{async: false}) do
    defaults = [
      inference_scanner: __MODULE__,
      inference_scan: %{harnesses: [], local_llms: []},
      inference_local_models: []
    ]

    original = Enum.map(defaults, fn {key, _} -> {key, Application.fetch_env(:jidoka, key)} end)

    ExUnit.Callbacks.on_exit(fn ->
      Enum.each(original, fn
        {key, {:ok, value}} -> Application.put_env(:jidoka, key, value)
        {key, :error} -> Application.delete_env(:jidoka, key)
      end)
    end)

    Enum.each(defaults, fn {key, value} -> Application.put_env(:jidoka, key, value) end)
    :ok
  end

  @impl true
  def scan(:connections) do
    Application.fetch_env!(:jidoka, :inference_scan)
  end

  def scan(:local) do
    %{harnesses: [], local_llms: Application.fetch_env!(:jidoka, :inference_local_models)}
  end
end
