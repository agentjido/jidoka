defmodule Jidoka.Inference.Credentials.Accounts do
  @moduledoc "Stores encrypted inference accounts and resolves a key for one approved model."

  alias Jidoka.Inference.Configuration
  alias Jidoka.Inference.Credentials.{Account, Domain}

  @options [domain: Domain, authorize?: false]
  @unavailable {:error, :inference_connection_unavailable}
  @invalid {:error, :invalid_inference_connection}

  @type summary :: %{id: String.t(), name: String.t(), model: String.t()}
  @type failure :: {:error, :invalid_inference_connection | :inference_connection_unavailable}

  @doc "Lists account names, IDs and models without loading keys."
  @spec list() :: {:ok, [summary()]} | failure()
  def list do
    case Ash.read(Account, @options) do
      {:ok, records} -> {:ok, records |> Enum.map(&summary/1) |> Enum.sort_by(&{&1.name, &1.id})}
      _ -> @unavailable
    end
  end

  @doc "Creates an account with a new ID and a fixed model."
  @spec create(map()) :: {:ok, summary()} | failure()
  def create(%{"name" => name, "model" => model, "api_key" => key})
      when is_binary(name) and is_binary(model) and is_binary(key) do
    with true <- valid?(name, 80) and valid?(model, 255) and valid?(key, 16_384),
         {:ok, model} <- Configuration.canonical_model(model) do
      attrs = %{
        id: "owner:" <> Ecto.UUID.generate(),
        name: String.trim(name),
        model: model,
        api_key: String.trim(key)
      }

      case Ash.create(Account, attrs, Keyword.put(@options, :action, :create)) do
        {:ok, record} -> {:ok, summary(record)}
        _ -> @unavailable
      end
    else
      _ -> @invalid
    end
  end

  def create(_), do: @invalid

  @doc "Replaces the encrypted key for all revisions that select this account."
  @spec rotate(String.t(), String.t()) :: {:ok, summary()} | failure()
  def rotate(id, key) do
    with true <- valid?(key, 16_384),
         {:ok, record} <- fetch(id),
         {:ok, updated} <-
           Ash.update(
             record,
             %{api_key: String.trim(key)},
             Keyword.put(@options, :action, :rotate)
           ) do
      {:ok, summary(updated)}
    else
      false -> @invalid
      _ -> @unavailable
    end
  end

  @doc "Deletes the account without clearing references from saved revisions."
  @spec revoke(String.t()) :: :ok | failure()
  def revoke(id) do
    with {:ok, record} <- fetch(id), :ok <- Ash.destroy(record, @options) do
      :ok
    else
      _ -> @unavailable
    end
  end

  @doc "Checks an editor selection against host grants. An empty value clears the selection."
  @spec selection(String.t(), String.t() | :keep) ::
          {:ok, summary() | nil | :keep} | failure() | {:error, :inference_connection_denied}
  def selection(_agent, ""), do: {:ok, nil}
  def selection(_agent, :keep), do: {:ok, :keep}

  def selection(agent, id) do
    with false <- Map.has_key?(Application.get_env(:jidoka, :inference_bindings, %{}), agent),
         {:ok, record} <- fetch(id) do
      {:ok, summary(record)}
    else
      true -> {:error, :inference_connection_denied}
      other -> other
    end
  end

  @doc "Loads the model and current key for one request. Never persist the result."
  @spec resolve(String.t()) :: {:ok, [String.t()], String.t()} | failure()
  def resolve(id) do
    with {:ok, record} <- fetch(id),
         {:ok, %{api_key: key}} when is_binary(key) and key != "" <-
           Ash.load(record, :api_key, @options) do
      {:ok, [record.model], key}
    else
      _ -> @unavailable
    end
  end

  defp fetch("owner:" <> _ = id) when byte_size(id) == 42 do
    case Ash.get(Account, id, @options) do
      {:ok, %Account{} = record} -> {:ok, record}
      _ -> @unavailable
    end
  end

  defp fetch(_), do: @unavailable

  defp summary(record), do: Map.take(record, [:id, :name, :model])

  defp valid?(value, max) do
    is_binary(value) and byte_size(value) <= max and String.valid?(value) and
      String.trim(value) != ""
  end
end
