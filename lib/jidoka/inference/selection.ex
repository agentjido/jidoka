defmodule Jidoka.Inference.Selection do
  @moduledoc false

  alias Jidoka.Inference.{Catalog, Configuration}

  @spec put(String.t() | atom(), String.t(), keyword()) :: :ok | {:error, term()}
  def put(role, model, opts \\ [])

  def put(role, model, opts) when is_binary(model) do
    with {:ok, model} <- Configuration.canonical_model(model) do
      if Keyword.get(opts, :allow_unavailable?, false) or model in Catalog.available_models(opts),
        do: Configuration.put(role, model, opts),
        else: {:error, :model_unavailable}
    end
  end

  def put(_role, _model, _opts), do: {:error, :invalid_model}
end
