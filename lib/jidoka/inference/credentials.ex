defmodule Jidoka.Inference.Credentials do
  @moduledoc false

  alias Jidoka.Inference.Catalog
  alias Jidoka.Inference.Credentials.Store

  @type provider :: atom()
  @type source :: :environment | :stored | :missing | :unknown

  defp providers do
    adapter_providers() ++
      Enum.map(Catalog.gateway_providers(), fn {id, env_vars, models} ->
        %{
          id: id,
          name: Catalog.provider_name(id),
          env_vars: env_vars,
          model_count: length(models)
        }
      end)
  end

  defp adapter_providers do
    keys =
      for id <- ReqLLM.Providers.list(),
          env_var = ReqLLM.Providers.get_env_key(id),
          is_binary(env_var) and String.ends_with?(env_var, ["_API_KEY", "_TOKEN"]),
          do: {id, env_var}

    # A shared variable supplies one vault entry. Other adapters can use their own saved key.
    owners =
      keys
      |> Enum.sort_by(fn {id, env_var} ->
        {env_var != String.upcase(to_string(id)) <> "_API_KEY", id}
      end)
      |> Enum.uniq_by(&elem(&1, 1))
      |> Map.new(fn {id, env_var} -> {env_var, id} end)

    Enum.map(keys, fn {id, env_var} ->
      %{
        id: id,
        name: Catalog.provider_name(id),
        env_vars: if(owners[env_var] == id, do: [env_var], else: []),
        model_count: id |> LLMDB.models() |> length()
      }
    end)
  end

  defp ordered_providers, do: Enum.sort_by(providers(), &{String.downcase(&1.name), &1.id})

  @spec statuses() :: [map()]
  def statuses do
    stored = stored_providers()

    Enum.map(ordered_providers(), fn provider ->
      provider
      |> Map.drop([:env_vars])
      |> Map.merge(%{env_var: display_env_var(provider), source: source(provider, stored)})
    end)
  end

  @spec configured_sources() :: %{optional(provider()) => :environment | :stored}
  def configured_sources do
    stored = stored_providers()

    for %{id: id} = provider <- providers(),
        source = source(provider, stored),
        source in [:environment, :stored],
        into: %{} do
      {id, source}
    end
  end

  defp stored_providers do
    case Store.list() do
      {:ok, credentials} -> MapSet.new(credentials, & &1.provider)
      {:error, _reason} -> nil
    end
  end

  @spec put(String.t(), String.t()) :: :ok | {:error, term()}
  def put(provider_id, api_key) do
    with {:ok, provider} <- resolve_provider(provider_id) do
      put_key(provider, api_key)
    end
  end

  defp put_key(%{id: id} = provider, api_key) when is_binary(api_key) do
    case String.trim(api_key) do
      "" ->
        {:error, :empty_api_key}

      api_key ->
        with {:ok, _credential} <- Store.put(id, api_key) do
          sync_provider(provider)
        end
    end
  end

  defp put_key(_provider, _api_key), do: {:error, :invalid_api_key}

  @doc false
  @spec import_environment() ::
          {:ok, [provider()]} | {:error, {:import_failed, provider(), term(), [provider()]}}
  def import_environment do
    keys =
      for provider <- ordered_providers(), key = environment_key(provider), do: {provider, key}

    keys
    |> Enum.reduce_while({:ok, []}, fn {%{id: id} = provider, key}, {:ok, imported} ->
      case put_key(provider, key) do
        :ok ->
          {:cont, {:ok, [id | imported]}}

        {:error, reason} ->
          {:halt, {:error, {:import_failed, id, reason, Enum.reverse(imported)}}}
      end
    end)
    |> case do
      {:ok, imported} -> {:ok, Enum.reverse(imported)}
      {:error, _reason} = error -> error
    end
  end

  @spec delete(String.t()) :: :ok | {:error, term()}
  def delete(provider_id) do
    with {:ok, %{id: id} = provider} <- resolve_provider(provider_id),
         :ok <- Store.delete(id) do
      sync_provider(provider)
    end
  end

  @doc false
  @spec sync() :: :ok | {:error, term()}
  def sync do
    with {:ok, credentials} <- Store.list() do
      stored = Map.new(credentials, &{&1.provider, &1})
      providers = Enum.filter(ordered_providers(), &Map.has_key?(stored, &1.id))

      Enum.reduce_while(providers, :ok, fn %{id: id} = provider, :ok ->
        case sync_provider(provider, Map.fetch!(stored, id)) do
          :ok -> {:cont, :ok}
          {:error, reason} -> {:halt, {:error, reason}}
        end
      end)
    end
  end

  defp source(%{id: id} = provider, stored) do
    cond do
      environment_key(provider) -> :environment
      is_nil(stored) -> :unknown
      MapSet.member?(stored, id) -> :stored
      true -> :missing
    end
  end

  defp sync_provider(%{id: id} = provider) do
    with {:ok, credential} <- Store.get(id), do: sync_provider(provider, credential)
  end

  defp sync_provider(%{id: id} = provider, credential) do
    credential = if environment_key(provider), do: nil, else: credential
    sync_stored_provider(credential, ReqLLM.Keys.config_key(id))
  end

  defp sync_stored_provider(nil, config_key), do: Application.delete_env(:req_llm, config_key)

  defp sync_stored_provider(credential, config_key) do
    with {:ok, api_key} <- Store.api_key(credential) do
      Application.put_env(:req_llm, config_key, api_key, persistent: false)
    end
  end

  defp resolve_provider(id) do
    case Enum.find(providers(), &(Atom.to_string(&1.id) == id)) do
      nil -> {:error, :unsupported_provider}
      provider -> {:ok, provider}
    end
  end

  defp display_env_var(%{env_vars: env_vars}) do
    Enum.find(env_vars, &present_env/1) || List.first(env_vars)
  end

  defp environment_key(%{env_vars: env_vars}), do: Enum.find_value(env_vars, &present_env/1)

  defp present_env(env_var) do
    case System.get_env(env_var) do
      key when is_binary(key) and key != "" -> key
      _other -> nil
    end
  end

  def discovery_key(id) do
    with %{} = provider <- Enum.find(providers(), &(&1.id == id)) do
      environment_key(provider) || Application.get_env(:req_llm, ReqLLM.Keys.config_key(id))
    end
  end
end
