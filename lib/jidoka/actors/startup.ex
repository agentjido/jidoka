defmodule Jidoka.Actors.Startup do
  @moduledoc """
  Synchronous startup gate for schema validation and durable Actor recovery.

  The endpoint starts only after this service returns successfully.
  """

  @doc false
  def child_spec(opts) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start, [opts]},
      restart: :transient,
      type: :worker
    }
  end

  @doc false
  def start(opts) do
    case run(opts) do
      :ok -> :ignore
      {:error, _reason} = error -> error
    end
  end

  @doc "Runs the ordered startup checks and reconciliation work."
  @spec run(keyword()) :: :ok | {:error, term()}
  def run(opts \\ []) do
    schema_check = Keyword.get(opts, :schema_check, &Jidoka.Release.Migrator.schema_check/0)
    seed_import = Keyword.get(opts, :seed_import, &Jidoka.Seeds.load/0)
    runtime_reconcile = Keyword.get(opts, :runtime_reconcile, &Jidoka.Actors.load/0)

    with :ok <- stage(:schema_check, schema_check),
         :ok <- maybe_stage(Keyword.get(opts, :load_seeds, true), :seed_import, seed_import),
         :ok <-
           maybe_stage(
             Keyword.get(opts, :reconcile_runtime, true),
             :runtime_reconcile,
             runtime_reconcile
           ) do
      :ok
    end
  end

  defp maybe_stage(true, name, operation), do: stage(name, operation)
  defp maybe_stage(false, _name, _operation), do: :ok

  defp stage(name, operation) do
    case operation.() do
      :ok -> :ok
      {:error, reason} -> {:error, {:startup_failed, name, reason}}
      other -> {:error, {:startup_failed, name, {:invalid_result, other}}}
    end
  rescue
    exception -> {:error, {:startup_failed, name, {:exception, Exception.message(exception)}}}
  catch
    kind, reason -> {:error, {:startup_failed, name, {kind, reason}}}
  end
end
