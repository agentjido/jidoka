defmodule Jidoka.Onboarding.Connection do
  @moduledoc false

  @sources [:environment, :stored, :local]

  @type t :: %{
          required(:source) => :environment | :stored | :local,
          required(:provider) => String.t(),
          required(:model) => String.t()
        }

  @spec normalize(map() | nil | term()) :: {:ok, t() | nil} | {:error, :invalid_connection}
  def normalize(nil), do: {:ok, nil}

  def normalize(connection) when is_map(connection) do
    with {:ok, source} <- normalize_source(fetch(connection, :source)),
         {:ok, provider} <- normalize_provider(fetch(connection, :provider)),
         {:ok, model} <- normalize_identifier(fetch(connection, :model), 512) do
      {:ok, %{source: source, provider: provider, model: model}}
    else
      _error -> {:error, :invalid_connection}
    end
  end

  def normalize(_connection), do: {:error, :invalid_connection}

  @spec attributes(t() | nil) :: map()
  def attributes(nil) do
    %{connection_source: nil, connection_provider: nil, connection_model: nil}
  end

  def attributes(connection) do
    %{
      connection_source: connection.source,
      connection_provider: connection.provider,
      connection_model: connection.model
    }
  end

  @spec present?(map()) :: boolean()
  def present?(state) do
    not is_nil(state.connection_source) and not is_nil(state.connection_provider) and
      not is_nil(state.connection_model)
  end

  @spec matches?(map(), t() | nil) :: boolean()
  def matches?(state, nil), do: not present?(state)

  def matches?(state, connection) do
    state.connection_source == connection.source and
      state.connection_provider == connection.provider and
      state.connection_model == connection.model
  end

  defp normalize_source(source) when source in @sources, do: {:ok, source}

  defp normalize_source(source) when is_binary(source) do
    case source |> String.trim() |> String.downcase() do
      "environment" -> {:ok, :environment}
      "stored" -> {:ok, :stored}
      "local" -> {:ok, :local}
      _source -> {:error, :invalid_connection}
    end
  end

  defp normalize_source(_source), do: {:error, :invalid_connection}

  defp normalize_provider(value) do
    with {:ok, value} <- normalize_identifier(value, 255) do
      {:ok, String.downcase(value)}
    end
  end

  defp normalize_identifier(value, max_length) when is_atom(value) do
    value |> Atom.to_string() |> normalize_identifier(max_length)
  end

  defp normalize_identifier(value, max_length) when is_binary(value) do
    value = String.trim(value)

    if value != "" and byte_size(value) <= max_length,
      do: {:ok, value},
      else: {:error, :invalid_connection}
  end

  defp normalize_identifier(_value, _max_length), do: {:error, :invalid_connection}

  defp fetch(map, key), do: Map.get(map, key, Map.get(map, Atom.to_string(key)))
end
