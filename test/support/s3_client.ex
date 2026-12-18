defmodule JidokaTest.S3Client do
  @moduledoc false
  @behaviour Jidoka.Storage.S3.Client

  @impl true
  def bucket_exists?(config, bucket) do
    send(config[:test_pid], {:s3, :bucket_exists?, bucket})
    result(config, :bucket_exists, true)
  end

  @impl true
  def create_bucket(config, bucket, region) do
    send(config[:test_pid], {:s3, :create_bucket, bucket, region})
    result(config, :create_bucket, :ok)
  end

  @impl true
  def put_bucket_encryption(config, bucket, encryption) do
    send(config[:test_pid], {:s3, :put_bucket_encryption, bucket, encryption})
    result(config, :put_bucket_encryption, :ok)
  end

  @impl true
  def bucket_encryption(config, bucket) do
    send(config[:test_pid], {:s3, :bucket_encryption, bucket})
    result(config, :bucket_encryption, :aes256)
  end

  defp result(config, key, default) do
    case Keyword.get(config, key, default) do
      operation when is_function(operation, 0) -> operation.()
      value -> value
    end
    |> normalize(key)
  end

  defp normalize({:ok, _value} = result, _key), do: result
  defp normalize({:error, _reason} = result, _key), do: result
  defp normalize(:ok, key) when key in [:create_bucket, :put_bucket_encryption], do: :ok
  defp normalize(value, _key), do: {:ok, value}
end
