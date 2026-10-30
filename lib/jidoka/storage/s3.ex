defmodule Jidoka.Storage.S3 do
  @moduledoc """
  Provisions and checks the S3-compatible object store.

  The Desktop launcher owns the local SeaweedFS process. This module owns the
  S3 API contract: the bucket must exist and must use AES-256 default bucket
  encryption before Jidoka starts.
  """

  alias Jidoka.Storage.S3.Client

  @type health :: %{
          enabled: boolean(),
          bucket: String.t(),
          encryption: Client.encryption()
        }

  @doc "Creates the configured bucket and verifies its default encryption."
  @spec ensure_ready(keyword()) :: :ok | {:error, term()}
  def ensure_ready(opts \\ configured_options()) do
    if Keyword.get(opts, :enabled, false) do
      with {:ok, config} <- validate_options(opts) do
        retry(fn -> provision(config) end, config.startup_attempts, config.startup_backoff_ms)
      end
    else
      :ok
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
          with {:ok, credentials} <- Jidoka.Storage.Credentials.fetch() do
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

        _other ->
          {:error, {:invalid_configuration, :credentials}}
      end
    end
  end

  defp provision(config) do
    with {:ok, exists?} <- check_bucket(config),
         :ok <- maybe_create_bucket(exists?, config),
         :ok <- ensure_encryption(config) do
      :ok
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
         {:ok, verified} <- read_encryption(config),
         :ok <- require_encryption(verified, config.encryption) do
      :ok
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

      {:error, _reason} ->
        Process.sleep(backoff_ms)
        retry(operation, attempts - 1, backoff_ms)
    end
  end

  defp fetch_module(opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} when is_atom(value) -> {:ok, value}
      _other -> {:error, {:invalid_configuration, key}}
    end
  end

  defp fetch_list(opts, key) do
    case Keyword.fetch(opts, key) do
      {:ok, value} when is_list(value) -> {:ok, value}
      _other -> {:error, {:invalid_configuration, key}}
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
