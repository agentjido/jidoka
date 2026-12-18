defmodule Jidoka.Storage.S3 do
  @moduledoc false

  alias Jidoka.Storage.Credentials
  alias Jidoka.Storage.S3.Client

  @type health :: %{
          enabled: boolean(),
          bucket: String.t(),
          encryption: Client.encryption()
        }

  @doc false
  def enabled?, do: Keyword.get(configured_options(), :enabled, false)

  @doc false
  def configuration do
    options = configured_options()

    if Keyword.get(options, :enabled, false) do
      %{enabled?: true, region: options[:region], encryption: options[:encryption]}
    else
      %{enabled?: false, region: nil, encryption: nil}
    end
  end

  @doc "Creates the configured bucket and verifies its default encryption."
  @spec ensure_ready(keyword()) :: :ok | {:error, term()}
  def ensure_ready(opts \\ configured_options()) do
    if Keyword.get(opts, :enabled, false) do
      provision_bucket(opts)
    else
      :ok
    end
  end

  defp provision_bucket(opts) do
    with {:ok, config} <- validate_options(opts) do
      retry(fn -> provision(config) end, config.startup_attempts, config.startup_backoff_ms)
    end
  end

  @doc "Checks the bucket and encryption setting without changing them."
  @spec health(keyword()) :: {:ok, health()} | {:error, term()}
  def health(opts \\ configured_options()) do
    if Keyword.get(opts, :enabled, false) do
      with {:ok, config} <- validate_options(opts),
           {:ok, true} <- check_bucket(config),
           {:ok, encryption} <- read_encryption(config),
           :ok <- require_encryption(encryption, config.encryption) do
        {:ok, %{enabled: true, bucket: config.bucket, encryption: encryption}}
      else
        {:ok, false} -> {:error, {:bucket_missing, Keyword.get(opts, :bucket)}}
        {:error, _reason} = error -> error
      end
    else
      {:ok, %{enabled: false, bucket: "", encryption: :none}}
    end
  end

  @doc false
  @spec adapter_options() :: {:ok, keyword()} | {:error, term()}
  def adapter_options do
    with {:ok, config} <- validate_options(configured_options()) do
      {:ok, [config: config.client_config, bucket: config.bucket, prefix: "/"]}
    end
  end

  defp configured_options do
    Application.get_env(:jidoka, __MODULE__, [])
  end

  defp validate_options(opts) do
    with {:ok, client} <- fetch_module(opts, :client),
         {:ok, client_config} <- fetch_client_config(opts),
         {:ok, bucket} <- fetch_string(opts, :bucket),
         {:ok, region} <- fetch_string(opts, :region),
         {:ok, encryption} <- fetch_encryption(opts),
         {:ok, startup_attempts} <- fetch_positive_integer(opts, :startup_attempts, 1),
         {:ok, startup_backoff_ms} <- fetch_non_negative_integer(opts, :startup_backoff_ms, 0) do
      {:ok,
       %{
         client: client,
         client_config: client_config,
         bucket: bucket,
         region: region,
         encryption: encryption,
         startup_attempts: startup_attempts,
         startup_backoff_ms: startup_backoff_ms
       }}
    end
  end

  defp fetch_client_config(opts) do
    with {:ok, base_config} <- fetch_list(opts, :client_config) do
      case Keyword.get(opts, :credentials, :inline) do
        :inline ->
          {:ok, base_config}

        :vault ->
          fetch_vault_config(base_config)

        _other ->
          {:error, {:invalid_configuration, :credentials}}
      end
    end
  end

  defp fetch_vault_config(base_config) do
    with {:ok, credentials} <- Credentials.fetch() do
      vault_config(base_config, credentials)
    end
  end

  defp vault_config(base_config, credentials) do
    config =
      base_config
      |> Keyword.put(:access_key_id, credentials.access_key_id)
      |> Keyword.put(:secret_access_key, credentials.secret_access_key)

    config =
      if credentials.session_token do
        Keyword.put(config, :security_token, credentials.session_token)
      else
        Keyword.delete(config, :security_token)
      end

    {:ok, config}
  end

  defp provision(config) do
    with {:ok, exists?} <- check_bucket(config),
         :ok <- maybe_create_bucket(exists?, config) do
      ensure_encryption(config)
    end
  end

  defp check_bucket(config) do
    case config.client.bucket_exists?(config.client_config, config.bucket) do
      {:ok, exists?} when is_boolean(exists?) -> {:ok, exists?}
      {:error, reason} -> {:error, {:bucket_check_failed, reason}}
      other -> {:error, {:bucket_check_failed, {:invalid_result, other}}}
    end
  end

  defp maybe_create_bucket(true, _config), do: :ok

  defp maybe_create_bucket(false, config) do
    case config.client.create_bucket(config.client_config, config.bucket, config.region) do
      :ok -> :ok
      {:error, reason} -> {:error, {:bucket_create_failed, reason}}
      other -> {:error, {:bucket_create_failed, {:invalid_result, other}}}
    end
  end

  defp ensure_encryption(config) do
    with {:ok, current} <- read_encryption(config),
         :ok <- maybe_put_encryption(current, config),
         {:ok, verified} <- read_encryption(config) do
      require_encryption(verified, config.encryption)
    end
  end

  defp read_encryption(config) do
    case config.client.bucket_encryption(config.client_config, config.bucket) do
      {:ok, encryption} when encryption in [:aes256, :aws_kms, :none] -> {:ok, encryption}
      {:error, reason} -> {:error, {:encryption_check_failed, reason}}
      other -> {:error, {:encryption_check_failed, {:invalid_result, other}}}
    end
  end

  defp maybe_put_encryption(encryption, %{encryption: encryption}), do: :ok

  defp maybe_put_encryption(_current, config) do
    case config.client.put_bucket_encryption(
           config.client_config,
           config.bucket,
           config.encryption
         ) do
      :ok -> :ok
      {:error, reason} -> {:error, {:encryption_write_failed, reason}}
      other -> {:error, {:encryption_write_failed, {:invalid_result, other}}}
    end
  end

  defp require_encryption(encryption, encryption), do: :ok

  defp require_encryption(actual, expected) do
    {:error, {:encryption_mismatch, %{expected: expected, actual: actual}}}
  end

  defp retry(operation, attempts, backoff_ms) do
    case operation.() do
      :ok ->
        :ok

      {:error, _reason} = error when attempts == 1 ->
        error

      {:error, _reason} = error ->
        if retryable?(error) do
          Process.sleep(backoff_ms)
          retry(operation, attempts - 1, backoff_ms)
        else
          error
        end
    end
  end

  defp retryable?({:error, {operation, reason}})
       when operation in [
              :bucket_check_failed,
              :bucket_create_failed,
              :encryption_check_failed,
              :encryption_write_failed
            ] do
    transient_reason?(reason)
  end

  defp retryable?(_error), do: false

  defp transient_reason?(reason) when reason in [:closed, :econnrefused, :nxdomain, :timeout],
    do: true

  defp transient_reason?({:http_error, status, _body}), do: transient_http_status?(status)

  defp transient_reason?({:http_error, status, _headers, _body}),
    do: transient_http_status?(status)

  defp transient_reason?({:error, reason}), do: transient_reason?(reason)
  defp transient_reason?(%{reason: reason}), do: transient_reason?(reason)
  defp transient_reason?(_reason), do: false

  defp transient_http_status?(status) when status in [408, 425, 429], do: true
  defp transient_http_status?(status) when status in 500..599, do: true
  defp transient_http_status?(_status), do: false

  defp fetch_module(opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} when is_atom(value) -> validate_client(value, key)
      _other -> {:error, {:invalid_configuration, key}}
    end
  end

  defp validate_client(client, key) do
    with {:module, _module} <- Code.ensure_loaded(client),
         true <-
           Enum.all?(Client.behaviour_info(:callbacks), fn {function, arity} ->
             function_exported?(client, function, arity)
           end) do
      {:ok, client}
    else
      _invalid -> {:error, {:invalid_configuration, key}}
    end
  end

  defp fetch_list(opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} when is_list(value) ->
        if Keyword.keyword?(value),
          do: {:ok, value},
          else: {:error, {:invalid_configuration, key}}

      _other ->
        {:error, {:invalid_configuration, key}}
    end
  end

  defp fetch_string(opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} when is_binary(value) and value != "" -> {:ok, value}
      _other -> {:error, {:invalid_configuration, key}}
    end
  end

  defp fetch_encryption(opts) do
    case Keyword.get(opts, :encryption, :aes256) do
      :aes256 -> {:ok, :aes256}
      _other -> {:error, {:invalid_configuration, :encryption}}
    end
  end

  defp fetch_positive_integer(opts, key, default) do
    case Keyword.get(opts, key, default) do
      value when is_integer(value) and value > 0 -> {:ok, value}
      _other -> {:error, {:invalid_configuration, key}}
    end
  end

  defp fetch_non_negative_integer(opts, key, default) do
    case Keyword.get(opts, key, default) do
      value when is_integer(value) and value >= 0 -> {:ok, value}
      _other -> {:error, {:invalid_configuration, key}}
    end
  end
end
