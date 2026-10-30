defmodule Jidoka.Storage.ObjectStore.Backend do
  @moduledoc false

  @callback put(keyword(), String.t(), binary(), keyword()) :: :ok | {:error, term()}
  @callback get(keyword(), String.t(), keyword()) :: {:ok, binary()} | {:error, term()}
  @callback delete(keyword(), String.t(), keyword()) :: :ok | {:error, term()}
end
