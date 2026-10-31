defmodule Jidoka.Storage.S3Test do
  use ExUnit.Case, async: true

  alias Jidoka.Storage.S3
  alias Jidoka.Storage.S3.Client.ExAws

  test "disabled storage needs no S3 service" do
    assert :ok = S3.ensure_ready(enabled: false)
    assert {:ok, %{enabled: false, encryption: :none}} = S3.health(enabled: false)
  end

  test "creates a missing bucket and verifies AES-256 encryption" do
    sequence = sequence([:none, :aes256])

    assert :ok =
             S3.ensure_ready(
               options(
                 bucket_exists: false,
                 bucket_encryption: sequence
               )
             )

    assert_received {:s3, :bucket_exists?, "jidoka"}
    assert_received {:s3, :create_bucket, "jidoka", "us-east-1"}
    assert_received {:s3, :bucket_encryption, "jidoka"}
    assert_received {:s3, :put_bucket_encryption, "jidoka", :aes256}
    assert_received {:s3, :bucket_encryption, "jidoka"}
  end

  test "keeps the verified encryption configuration" do
    assert :ok = S3.ensure_ready(options())

    assert_received {:s3, :bucket_exists?, "jidoka"}
    assert_received {:s3, :bucket_encryption, "jidoka"}
    assert_received {:s3, :bucket_encryption, "jidoka"}
    refute_received {:s3, :create_bucket, _, _}
    refute_received {:s3, :put_bucket_encryption, _, _}
  end

  test "fails when SeaweedFS does not keep the required encryption setting" do
    assert {:error, {:encryption_mismatch, %{expected: :aes256, actual: :aws_kms}}} =
             S3.ensure_ready(options(bucket_encryption: :aws_kms))

    assert_received {:s3, :put_bucket_encryption, "jidoka", :aes256}
  end

  test "health is read-only" do
    assert {:ok, %{enabled: true, bucket: "jidoka", encryption: :aes256}} =
             S3.health(options())

    refute_received {:s3, :create_bucket, _, _}
    refute_received {:s3, :put_bucket_encryption, _, _}
  end

  test "health reports a missing bucket" do
    assert {:error, {:bucket_missing, "jidoka"}} =
             S3.health(options(bucket_exists: false))
  end

  test "rejects a client that does not implement the S3 behaviour" do
    assert {:error, {:invalid_configuration, :client}} =
             S3.ensure_ready(options(client: String))
  end

  test "rejects a non-keyword client configuration" do
    assert {:error, {:invalid_configuration, :client_config}} =
             S3.ensure_ready(options(client_config: [:invalid]))
  end

  test "retries a temporary bucket check failure" do
    sequence = sequence([{:error, :econnrefused}, true])

    assert :ok =
             S3.ensure_ready(
               options(bucket_exists: sequence, startup_attempts: 2, startup_backoff_ms: 0)
             )

    assert_received {:s3, :bucket_exists?, "jidoka"}
    assert_received {:s3, :bucket_exists?, "jidoka"}
  end

  test "retries a temporary bucket creation failure" do
    create_sequence = sequence([{:error, :econnrefused}, :ok])

    assert :ok =
             S3.ensure_ready(
               options(
                 bucket_exists: false,
                 create_bucket: create_sequence,
                 startup_attempts: 2,
                 startup_backoff_ms: 0
               )
             )

    assert_received {:s3, :create_bucket, "jidoka", "us-east-1"}
    assert_received {:s3, :create_bucket, "jidoka", "us-east-1"}
  end

  test "retries a temporary encryption write failure" do
    encryption_sequence = sequence([:none, :none, :aes256])
    write_sequence = sequence([{:error, :econnrefused}, :ok])

    assert :ok =
             S3.ensure_ready(
               options(
                 bucket_encryption: encryption_sequence,
                 put_bucket_encryption: write_sequence,
                 startup_attempts: 2,
                 startup_backoff_ms: 0
               )
             )

    assert_received {:s3, :put_bucket_encryption, "jidoka", :aes256}
    assert_received {:s3, :put_bucket_encryption, "jidoka", :aes256}
  end

  test "does not retry a permanent bucket check failure" do
    sequence = sequence([{:error, :access_denied}, true])

    assert {:error, {:bucket_check_failed, :access_denied}} =
             S3.ensure_ready(
               options(bucket_exists: sequence, startup_attempts: 2, startup_backoff_ms: 0)
             )

    assert_received {:s3, :bucket_exists?, "jidoka"}
    refute_received {:s3, :bucket_exists?, "jidoka"}
  end

  test "wraps bucket creation failures" do
    assert {:error, {:bucket_create_failed, :access_denied}} =
             S3.ensure_ready(
               options(bucket_exists: false, create_bucket: {:error, :access_denied})
             )
  end

  test "rejects invalid client results" do
    assert {:error, {:bucket_check_failed, {:invalid_result, {:ok, :invalid}}}} =
             S3.ensure_ready(options(bucket_exists: :invalid))
  end

  test "wraps encryption read and write failures" do
    assert {:error, {:encryption_check_failed, :access_denied}} =
             S3.ensure_ready(options(bucket_encryption: {:error, :access_denied}))

    assert {:error, {:encryption_write_failed, :access_denied}} =
             S3.ensure_ready(
               options(
                 bucket_encryption: :none,
                 put_bucket_encryption: {:error, :access_denied}
               )
             )
  end

  test "reads SeaweedFS bucket encryption responses" do
    assert {:ok, :aes256} =
             ExAws.parse_encryption("<SSEAlgorithm>AES256</SSEAlgorithm>")

    assert {:ok, :aws_kms} =
             ExAws.parse_encryption("<s3:SSEAlgorithm>aws:kms</s3:SSEAlgorithm>")

    assert {:error, {:invalid_encryption_response, "<empty/>"}} =
             ExAws.parse_encryption("<empty/>")
  end

  defp options(overrides \\ []) do
    {client_overrides, storage_overrides} =
      Keyword.split(overrides, [
        :bucket_exists,
        :create_bucket,
        :put_bucket_encryption,
        :bucket_encryption
      ])

    Keyword.merge(
      [
        enabled: true,
        client: JidokaTest.S3Client,
        client_config: Keyword.merge([test_pid: self()], client_overrides),
        bucket: "jidoka",
        region: "us-east-1",
        encryption: :aes256,
        startup_attempts: 1,
        startup_backoff_ms: 0
      ],
      storage_overrides
    )
  end

  defp sequence(values) do
    key = {__MODULE__, make_ref()}

    fn ->
      case Process.get(key, values) do
        [value | rest] ->
          Process.put(key, rest)
          value

        [] ->
          flunk("the S3 test response sequence is empty")
      end
    end
  end
end
