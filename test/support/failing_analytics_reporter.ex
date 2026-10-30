defmodule Jidoka.FailingAnalyticsReporter do
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Jidoka.Analytics.Reporter

  @impl true
  def report(_event), do: {:error, RuntimeError.exception("private reporter failure")}
end
