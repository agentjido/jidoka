defmodule Jidoka.Inference.Credentials do
  @moduledoc false

  alias Jidoka.Inference.Credentials.Store

  @preferred_providers [:openai, :anthropic, :google, :openrouter, :groq, :deepseek]
  @non_key_providers [
    :amazon_bedrock,
    :azure,
    :github_copilot,
    :google_vertex,
    :lmstudio,
    :ollama,
    :openai_codex,
    :vllm
  ]

  @type provider :: atom()
  @type source :: :environment | :stored | :missing | :unknown

  @spec providers() :: [map()]
  def providers do
    supported = ReqLLM.Providers.list() |> MapSet.new()

    LLMDB.providers()
    |> Enum.filter(fn provider ->
      MapSet.member?(supported, provider.id) and
        provider.catalog_only != true and
        provider.id not in @non_key_providers
    end)
    |> Enum.map(fn provider ->
      %{
        id: provider.id,
        name: provider.name || humanize(provider.id),
        env_var: ReqLLM.Keys.env_var_name(provider.id),
        model_count: provider.id |> LLMDB.models() |> length(),
        preferred: provider.id in @preferred_providers
      }
    end)
    |> Enum.sort_by(&provider_sort_key/1)
  end

  @spec fetch_provider(String.t()) :: {:ok, map()} | {:error, :unsupported_provider}
  def fetch_provider(value) when is_binary(value) do
    case Enum.find(providers(), &(Atom.to_string(&1.id) == value)) do
      nil -> {:error, :unsupported_provider}
      provider -> {:ok, provider}
    end
  end

  @spec statuses() :: [map()]
  def statuses do
    case stored_providers() do
      {:ok, stored} ->
        Enum.map(providers(), &Map.put(&1, :source, source(&1, stored)))

      {:error, _reason} ->
        Enum.map(providers(), fn provider ->
          source = if environment_key?(provider.id), do: :environment, else: :unknown
          Map.put(provider, :source, source)
        end)
    end
  end

  @spec put(provider(), String.t()) :: :ok | {:error, term()}
  def put(provider, api_key) when is_atom(provider) and is_binary(api_key) do
    api_key = String.trim(api_key)

    with :ok <- validate_provider(provider),
         :ok <- validate_api_key(api_key),
         {:ok, _credential} <- persist(provider, api_key) do
      sync_provider(provider)
    end
  end

  @doc false
  @spec import_environment() ::
          {:ok, [provider()]} | {:error, {:import_failed, provider(), term(), [provider()]}}
  def import_environment do
    statuses()
    |> Enum.filter(&(&1.source == :environment))
    |> Enum.reduce_while({:ok, []}, fn provider, {:ok, imported} ->
      with {:ok, api_key, :system} <- ReqLLM.Keys.get(provider.id),
           :ok <- put(provider.id, api_key) do
        {:cont, {:ok, [provider.id | imported]}}
      else
        {:error, reason} ->
          {:halt, {:error, {:import_failed, provider.id, reason, Enum.reverse(imported)}}}

        unexpected ->
          {:halt, {:error, {:import_failed, provider.id, unexpected, Enum.reverse(imported)}}}
      end
    end)
    |> case do
      {:ok, imported} -> {:ok, Enum.reverse(imported)}
      {:error, _reason} = error -> error
    end
  end

  @spec delete(provider()) :: :ok | {:error, term()}
  def delete(provider) when is_atom(provider) do
    with :ok <- validate_provider(provider),
         :ok <- delete_stored(provider) do
      sync_provider(provider)
    end
  end

  @doc false
  @spec sync() :: :ok | {:error, term()}
  def sync do
    with {:ok, credentials} <- Store.list() do
      stored = Map.new(credentials, &{&1.provider, &1})

      Enum.reduce_while(providers(), :ok, fn %{id: provider}, :ok ->
        case sync_provider(provider, Map.get(stored, provider)) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
    end
  end

  defp source(%{id: provider}, stored) do
    cond do
      environment_key?(provider) -> :environment
      MapSet.member?(stored, provider) -> :stored
      true -> :missing
    end
  end

  defp stored_providers do
    case Store.list() do
      {:ok, credentials} -> {:ok, MapSet.new(credentials, & &1.provider)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp persist(provider, api_key), do: Store.put(provider, api_key)

  defp delete_stored(provider), do: Store.delete(provider)

  defp sync_provider(provider) do
    config_key = ReqLLM.Keys.config_key(provider)

    if environment_key?(provider) do
      Application.delete_env(:req_llm, config_key)
      :ok
    else
      with {:ok, credential} <- Store.get(provider) do
        sync_stored_provider(credential, config_key)
      end
    end
  end

  defp sync_provider(provider, credential) do
    config_key = ReqLLM.Keys.config_key(provider)

    if environment_key?(provider) do
      Application.delete_env(:req_llm, config_key)
      :ok
    else
      sync_stored_provider(credential, config_key)
    end
  end

  defp sync_stored_provider(nil, config_key) do
    Application.delete_env(:req_llm, config_key)
    :ok
  end

  defp sync_stored_provider(credential, config_key) do
    with {:ok, api_key} <- Store.api_key(credential) do
      Application.put_env(:req_llm, config_key, api_key, persistent: false)
      :ok
    end
  end

  defp validate_provider(provider) do
    if Enum.any?(providers(), &(&1.id == provider)),
      do: :ok,
      else: {:error, :unsupported_provider}
  end

  defp validate_api_key(""), do: {:error, :empty_api_key}
  defp validate_api_key(_api_key), do: :ok

  defp environment_key?(provider) do
    match?({:ok, _key, :system}, ReqLLM.Keys.get(provider))
  end

  defp provider_sort_key(provider) do
    preferred_index = Enum.find_index(@preferred_providers, &(&1 == provider.id))
    {is_nil(preferred_index), preferred_index || 0, String.downcase(provider.name)}
  end

  defp humanize(provider) do
    provider
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map_join(" ", &String.capitalize/1)
  end
end
