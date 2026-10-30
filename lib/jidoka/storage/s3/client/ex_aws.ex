defmodule Jidoka.Storage.S3.Client.ExAws do
  @moduledoc false

  @behaviour Jidoka.Storage.S3.Client

  alias ExAws.Operation.S3

  @encryption_xml """
  <ServerSideEncryptionConfiguration xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
    <Rule>
      <ApplyServerSideEncryptionByDefault>
        <SSEAlgorithm>AES256</SSEAlgorithm>
      </ApplyServerSideEncryptionByDefault>
    </Rule>
  </ServerSideEncryptionConfiguration>
  """

  @impl true
  def bucket_exists?(config, bucket) do
    case ExAws.S3.head_bucket(bucket) |> ExAws.request(config) do
      {:ok, _response} -> {:ok, true}
      {:error, reason} -> if http_status(reason) == 404, do: {:ok, false}, else: {:error, reason}
    end
  end

  @impl true
  def create_bucket(config, bucket, region) do
    case ExAws.S3.put_bucket(bucket, region) |> ExAws.request(config) do
      {:ok, _response} ->
        :ok

      {:error, reason} when elem(reason, 0) == :http_error ->
        accept_create_race(config, bucket, reason)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def put_bucket_encryption(config, bucket, :aes256) do
    operation = %S3{
      http_method: :put,
      bucket: bucket,
      path: "/",
      resource: "encryption",
      body: @encryption_xml,
      headers: %{
        "content-md5" => Base.encode64(:crypto.hash(:md5, @encryption_xml)),
        "content-type" => "application/xml"
      }
    }

    case ExAws.request(operation, config) do
      {:ok, _response} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  def put_bucket_encryption(_config, _bucket, encryption) do
    {:error, {:unsupported_encryption, encryption}}
  end

  @impl true
  def bucket_encryption(config, bucket) do
    operation = %S3{
      http_method: :get,
      bucket: bucket,
      path: "/",
      resource: "encryption"
    }

    case ExAws.request(operation, config) do
      {:ok, %{body: body}} when is_binary(body) -> parse_encryption(body)
      {:ok, response} -> {:error, {:invalid_encryption_response, response}}
      {:error, reason} -> if http_status(reason) == 404, do: {:ok, :none}, else: {:error, reason}
    end
  end

  @doc false
  @spec parse_encryption(String.t()) ::
          {:ok, Jidoka.Storage.S3.Client.encryption()} | {:error, term()}
  def parse_encryption(xml) when is_binary(xml) do
    pattern =
      ~r/<(?:[A-Za-z0-9_]+:)?SSEAlgorithm>\s*(AES256|aws:kms)\s*<\/(?:[A-Za-z0-9_]+:)?SSEAlgorithm>/

    case Regex.run(pattern, xml, capture: :all_but_first) do
      ["AES256"] -> {:ok, :aes256}
      ["aws:kms"] -> {:ok, :aws_kms}
      nil -> {:error, {:invalid_encryption_response, xml}}
    end
  end

  defp accept_create_race(config, bucket, reason) do
    if http_status(reason) == 409 do
      case bucket_exists?(config, bucket) do
        {:ok, true} -> :ok
        {:ok, false} -> {:error, reason}
        {:error, _check_reason} -> {:error, reason}
      end
    else
      {:error, reason}
    end
  end

  defp http_status({:http_error, status, _body}) when is_integer(status), do: status
  defp http_status({:http_error, status, _headers, _body}) when is_integer(status), do: status
  defp http_status(_reason), do: nil
end
