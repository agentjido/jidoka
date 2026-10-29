defmodule Jidoka.InferenceScannerStub do
  @behaviour Jidoka.Inference.Scanner

  @impl true
  def scan do
    Application.fetch_env!(:jidoka, :inference_scan)
  end
end
