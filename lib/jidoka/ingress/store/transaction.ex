defmodule Jidoka.Ingress.Store.Transaction do
  @moduledoc false

  alias Jidoka.Ingress.{Credential, Inbox, Item, LifecycleEntry}

  @resources [Inbox, Item, Credential, LifecycleEntry]
  @transaction_error_key {__MODULE__, :transaction_error}
  @storage_error :inbox_storage_error

  def transact(operation) when is_function(operation, 0) do
    Process.delete(@transaction_error_key)
    result = Ash.transact(@resources, operation, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _error} when not is_nil(original_error) -> {:error, original_error}
      {:error, _error} -> {:error, @storage_error}
    end
  after
    Process.delete(@transaction_error_key)
  end

  def halt(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end
end
