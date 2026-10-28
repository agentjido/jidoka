defmodule Jidoka.AIConnectionDetectorStub do
  @behaviour Jidoka.AIConnections

  @impl true
  def scan do
    Application.fetch_env!(:jidoka, :ai_connection_scan)
  end
end
