defmodule Jidoka.FailingAnalyticsReporter do
  @behaviour Jidoka.Analytics.Reporter

  @impl true
  def report(_event), do: {:error, RuntimeError.exception("private reporter failure")}
end
