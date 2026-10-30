defmodule Jidoka.InferenceScannerStub do
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Jidoka.Inference.Scanner

  @impl true
  def scan do
    Application.fetch_env!(:jidoka, :inference_scan)
  end
end
