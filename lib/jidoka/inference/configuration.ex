defmodule Jidoka.Inference.Configuration do
  @moduledoc false

  alias Jidoka.Settings

  @prefix "models."

  @doc "Writes a configuration value for an inference connection."
  @spec put(String.t() | atom(), String.t(), keyword()) :: :ok | {:error, term()}
  def put(name, model, opts) do
    with {:ok, key} <- alias_key(name),
         {:ok, model} <- canonical_model(model) do
      Settings.put(key, model, Keyword.take(opts, [:scope, :updated_by]))
    end
  end

  @doc "Removes an inference configuration entry."
  @spec delete(String.t() | atom(), keyword()) :: :ok | {:error, term()}
  def delete(name, opts) do
    with {:ok, key} <- alias_key(name) do
      Settings.delete(key, Keyword.take(opts, [:scope]))
    end
  end

  @doc "Lists configured inference connections."
  @spec list(keyword()) :: {:ok, %{String.t() => String.t()}} | {:error, term()}
  def list(opts) do
    with {:ok, settings} <- model_settings(opts) do
      aliases =
        for {@prefix <> name, model} <- settings,
            {:ok, _key} <- [alias_key(name)],
            {:ok, model} <- [canonical_model(model)],
            into: %{},
            do: {name, model}

      {:ok, aliases}
    end
  end

  defp model_settings(opts) do
    case Keyword.fetch(opts, :settings) do
      {:ok, settings} when is_map(settings) -> {:ok, settings}
      {:ok, _invalid} -> {:ok, %{}}
      :error -> list_settings(Keyword.get(opts, :scope, :system))
    end
  end

  defp list_settings({:user, user_id}) do
    with {:ok, system} <- Settings.list(),
         {:ok, user} <- Settings.list_for_user(user_id) do
      {:ok, Map.merge(system, user)}
    end
  end

  defp list_settings(scope), do: Settings.list(scope: scope)

  defp alias_key(name) when is_atom(name) and not is_nil(name),
    do: name |> Atom.to_string() |> alias_key()

  defp alias_key(name) when is_binary(name) do
    name = String.trim(name)

    if byte_size(name) <= 100 and Regex.match?(~r/\A[a-z][a-z0-9]*(?:[_-][a-z0-9]+)*\z/, name),
      do: {:ok, @prefix <> name},
      else: {:error, :invalid_model_role}
  end

  defp alias_key(_name), do: {:error, :invalid_model_role}

  @doc "Normalizes the selected model reference."
  def canonical_model(model) when is_binary(model) do
    case LLMDB.parse(String.trim(model)) do
      {:ok, reference} -> {:ok, LLMDB.format(reference)}
      {:error, _reason} -> {:error, :invalid_model}
    end
  end

  def canonical_model(_model), do: {:error, :invalid_model}
end
