defmodule Jidoka.System do
  use Boundary, deps: [Jidoka.Release]

  @moduledoc "Reports the health of Agent definition storage."

  @spec health() :: map()
  def health do
    case Jidoka.Release.audit_report() do
      {:ok, audit} ->
        %{
          status: :healthy,
          target: audit.compiled_target,
          agent_count: audit.agent_count,
          revision_count: audit.revision_count
        }

      {:error, reason} ->
        %{status: :unavailable, error: reason}
    end
  end
end
