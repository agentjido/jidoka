defmodule Jidoka.Startup do
  use Boundary,
    deps: [Jidoka.{Accounts, Agents, Inference, Release, Storage}]

  @moduledoc """
  Runs the synchronous application startup gate.

  The endpoint starts only after schema validation, storage credential import,
  object storage setup, development owner setup, and Agent reconciliation
  succeed in that order.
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

  @doc "Runs schema, storage, credential, development owner, and Agent checks in order."
  @spec run(keyword()) :: :ok | {:error, term()}
  def run(opts \\ []) do
    schema_check = Keyword.get(opts, :schema_check, &Jidoka.Release.check_schema/0)

    storage_credentials =
      Keyword.get(opts, :storage_credentials, &Jidoka.Storage.Credentials.sync/0)

    object_storage = Keyword.get(opts, :object_storage, &Jidoka.Storage.S3.ensure_ready/0)
    credential_sync = Keyword.get(opts, :credential_sync, &Jidoka.Inference.sync_credentials/0)

    development_seed =
      Keyword.get(opts, :development_seed, &Jidoka.Accounts.load_development_seed/0)

    agent_reconcile = Keyword.get(opts, :runtime_reconcile, &Jidoka.Agents.reconcile/0)

    with :ok <- stage(:schema_check, schema_check),
         :ok <- stage(:storage_credentials, storage_credentials),
         :ok <- stage(:object_storage, object_storage),
         :ok <- stage(:credential_sync, credential_sync),
         :ok <-
           maybe_stage(
             Keyword.get(opts, :load_development_seed, true),
             :development_seed,
             development_seed
           ),
         :ok <-
           maybe_stage(
             Keyword.get(opts, :reconcile_runtime, true),
             :runtime_reconcile,
             agent_reconcile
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
