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

  @doc "Lists provider credential status without returning secrets."
  @spec statuses() :: [map()]
  def statuses do
    stored = stored_providers()

    Enum.map(ordered_providers(), fn provider ->
      provider
      |> Map.drop([:env_vars])
      |> Map.merge(%{env_var: display_env_var(provider), source: source(provider, stored)})
    end)
  end

  @doc "Lists the configured provider credential sources."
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

  @doc "Saves a provider credential."
  @spec put(String.t(), String.t()) :: :ok | {:error, term()}
  def put(provider_id, api_key) do
    with {:ok, provider} <- resolve_provider(provider_id) do
      put_key(provider, api_key)
    end
  end

  defp put_key(%{id: id}, api_key) when is_binary(api_key) do
    case String.trim(api_key) do
      "" ->
        {:error, :empty_api_key}

      api_key ->
        with {:ok, _credential} <- Store.put(id, api_key), do: :ok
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

  @doc "Removes a stored provider credential."
  @spec delete(String.t()) :: :ok | {:error, term()}
  def delete(provider_id) do
    with {:ok, %{id: id}} <- resolve_provider(provider_id), do: Store.delete(id)
  end

  @doc false
  @spec sync() :: :ok | {:error, term()}
  def sync do
    with {:ok, credentials} <- Store.list() do
      Enum.reduce_while(credentials, :ok, &sync_credential/2)
    end
  end

  defp sync_credential(credential, :ok) do
    case Store.api_key(credential) do
      {:ok, _key} -> {:cont, :ok}
      {:error, _reason} = error -> {:halt, error}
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

  @doc "Gets the credential that provider discovery can use."
  def discovery_key(id) do
    with %{} = provider <- Enum.find(providers(), &(&1.id == id)) do
      environment_key(provider) || stored_key(id)
    end
  end

  @doc "Adds the selected provider credential to request options when necessary."
  def request_options(model, opts) do
    with false <- Keyword.has_key?(opts, :api_key),
         false <- tuple_api_key?(model),
         {:ok, %{provider: provider}} <- ReqLLM.model(model),
         key when is_binary(key) <- discovery_key(provider) do
      Keyword.put(opts, :api_key, key)
    else
      _other -> opts
    end
  end

  defp tuple_api_key?({_provider, _id, opts}) when is_list(opts),
    do: Keyword.has_key?(opts, :api_key)

  defp tuple_api_key?(_model), do: false

  defp stored_key(id) do
    with {:ok, credential} when not is_nil(credential) <- Store.get(id),
         {:ok, key} <- Store.api_key(credential) do
      key
    else
      _other -> nil
    end
  end
end
