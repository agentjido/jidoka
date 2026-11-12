defmodule JidokaOps.Operations.ConnectCatalog do
  @moduledoc false

  alias JidokaOps.MCP.ConnectCatalog
  alias JidokaOps.Principal

  @spec list(Principal.t(), map()) :: {:ok, map()} | {:error, map()}
  def list(%Principal{kind: :owner}, input), do: ConnectCatalog.list(input)

  @spec search(Principal.t(), map()) :: {:ok, map()} | {:error, map()}
  def search(%Principal{kind: :owner}, input), do: ConnectCatalog.search(input)

  @spec get(Principal.t(), map()) :: {:ok, map()} | {:error, map()}
  def get(%Principal{kind: :owner}, input), do: ConnectCatalog.get(input)
end
