defmodule Jidoka.Credentials do
  @moduledoc "Encrypted provider credentials used by local and hosted Jidoka runtimes."

  alias Jidoka.Credentials.{Domain, ProviderCredential}

  @providers [
    %{id: :openai, name: "OpenAI", env_var: "OPENAI_API_KEY"},
    %{id: :anthropic, name: "Anthropic", env_var: "ANTHROPIC_API_KEY"},
    %{id: :google, name: "Google", env_var: "GOOGLE_API_KEY"},
    %{id: :groq, name: "Groq", env_var: "GROQ_API_KEY"}
  ]

  @type provider :: :anthropic | :google | :groq | :openai
  @type source :: :environment | :stored | :missing

  @spec providers() :: [map()]
  def providers, do: @providers

  @spec statuses() :: [map()]
  def statuses do
    stored = stored_providers()

    Enum.map(@providers, fn provider ->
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
    Enum.reduce_while(@providers, :ok, fn %{id: provider}, :ok ->
      case sync_provider(provider) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp source(%{id: provider, env_var: env_var}, stored) do
    cond do
      present?(System.get_env(env_var)) -> :environment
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
    env_var = ReqLLM.Keys.env_var_name(provider)
    config_key = ReqLLM.Keys.config_key(provider)

    if present?(System.get_env(env_var)) do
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
    if Enum.any?(@providers, &(&1.id == provider)),
      do: :ok,
      else: {:error, :unsupported_provider}
  end

  defp validate_api_key(""), do: {:error, :empty_api_key}
  defp validate_api_key(_api_key), do: :ok

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
