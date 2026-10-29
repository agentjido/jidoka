defmodule Jidoka.Credentials do
  @moduledoc "Encrypted provider credentials used by local and hosted Jidoka runtimes."

  alias Jidoka.Credentials.{Domain, ProviderCredential}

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
  @type source :: :environment | :stored | :missing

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
    stored = stored_providers()

    Enum.map(providers(), fn provider ->
      Map.put(provider, :source, source(provider, stored))
    end)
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

  @doc "Copies all supported process-environment keys into the encrypted Jidoka vault."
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

  @doc "Loads stored credentials into ReqLLM without overriding process environment variables."
  @spec sync() :: :ok | {:error, term()}
  def sync do
    Enum.reduce_while(providers(), :ok, fn %{id: provider}, :ok ->
      case sync_provider(provider) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp source(%{id: provider}, stored) do
    cond do
      environment_key?(provider) -> :environment
      MapSet.member?(stored, provider) -> :stored
      true -> :missing
    end
  end

  defp stored_providers do
    case Ash.read(ProviderCredential, domain: Domain, authorize?: false) do
      {:ok, credentials} -> MapSet.new(credentials, & &1.provider)
      {:error, _reason} -> MapSet.new()
    end
  end

  defp persist(provider, api_key) do
    case Ash.get(ProviderCredential, provider,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} ->
        ProviderCredential
        |> Ash.Changeset.for_create(:create, %{provider: provider, api_key: api_key})
        |> Ash.create(domain: Domain, authorize?: false)

      {:ok, credential} ->
        credential
        |> Ash.Changeset.for_update(:replace, %{api_key: api_key})
        |> Ash.update(domain: Domain, authorize?: false)

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp delete_stored(provider) do
    case Ash.get(ProviderCredential, provider,
           domain: Domain,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} -> :ok
      {:ok, credential} -> Ash.destroy(credential, domain: Domain, authorize?: false)
      {:error, reason} -> {:error, reason}
    end
  end

  defp sync_provider(provider) do
    config_key = ReqLLM.Keys.config_key(provider)

    if environment_key?(provider) do
      Application.delete_env(:req_llm, config_key)
      :ok
    else
      sync_stored_provider(provider, config_key)
    end
  end

  defp sync_stored_provider(provider, config_key) do
    with {:ok, credential} <-
           Ash.get(ProviderCredential, provider,
             domain: Domain,
             authorize?: false,
             not_found_error?: false
           ) do
      case credential do
        nil ->
          Application.delete_env(:req_llm, config_key)
          :ok

        credential ->
          with {:ok, credential} <- Ash.load(credential, :api_key, domain: Domain) do
            Application.put_env(:req_llm, config_key, credential.api_key, persistent: false)
            :ok
          end
      end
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
