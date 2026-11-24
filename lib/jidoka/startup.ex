defmodule Jidoka.Startup do
  use Boundary,
    deps: [Jidoka.{Inference, Release, Storage}]

  @moduledoc """
  Runs the synchronous application startup gate.

  The endpoint starts only after schema validation, credential import, object
  and storage setup succeed in that order.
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

  @doc "Runs schema, storage, and credential checks in order."
  @spec run(keyword()) :: :ok | {:error, term()}
  def run(opts \\ []) do
    schema_check = Keyword.get(opts, :schema_check, &Jidoka.Release.check_schema/0)

    storage_credentials =
      Keyword.get(opts, :storage_credentials, &Jidoka.Storage.sync_object_credentials/0)

    object_storage = Keyword.get(opts, :object_storage, &Jidoka.Storage.ensure_object_storage/0)
    credential_sync = Keyword.get(opts, :credential_sync, &Jidoka.Inference.sync_credentials/0)

    with :ok <- stage(:schema_check, schema_check),
         :ok <- stage(:storage_credentials, storage_credentials),
         :ok <- stage(:object_storage, object_storage),
         :ok <- stage(:credential_sync, credential_sync) do
      :ok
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
