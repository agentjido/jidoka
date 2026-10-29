defmodule Jidoka.Startup do
  @moduledoc """
  Runs the synchronous application startup gate.

  The endpoint starts only after schema validation, seed import, and Actor
  reconciliation succeed in that order.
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

  @doc "Runs schema check, seed import, and Actor reconciliation in order."
  @spec run(keyword()) :: :ok | {:error, term()}
  def run(opts \\ []) do
    schema_check = Keyword.get(opts, :schema_check, &Jidoka.Release.Migrator.schema_check/0)
    credential_sync = Keyword.get(opts, :credential_sync, &Jidoka.Inference.sync_credentials/0)
    seed_import = Keyword.get(opts, :seed_import, &load_seeds/0)
    actor_reconcile = Keyword.get(opts, :runtime_reconcile, &Jidoka.Actors.reconcile/0)

    with :ok <- stage(:schema_check, schema_check),
         :ok <- stage(:credential_sync, credential_sync),
         :ok <- maybe_stage(Keyword.get(opts, :load_seeds, true), :seed_import, seed_import),
         :ok <-
           maybe_stage(
             Keyword.get(opts, :reconcile_runtime, true),
             :runtime_reconcile,
             actor_reconcile
           ) do
      :ok
    end
  end

  defp maybe_stage(true, name, operation), do: stage(name, operation)
  defp maybe_stage(false, _name, _operation), do: :ok

  defp load_seeds do
    with :ok <- Jidoka.Accounts.DevelopmentSeed.load() do
      Jidoka.Actors.Seeds.load()
    end
  end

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
