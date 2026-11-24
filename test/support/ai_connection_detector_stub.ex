defmodule Jidoka.InferenceScannerStub do
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Jidoka.Inference.Scanner

  @impl true
  def scan(:connections) do
    Application.fetch_env!(:jidoka, :inference_scan)
  end

  def scan(:local) do
    %{harnesses: [], local_llms: Application.fetch_env!(:jidoka, :inference_local_models)}
  end
end
