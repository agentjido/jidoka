defmodule Jidoka.Storage.S3Test do
  use ExUnit.Case, async: true

  @moduletag :unit

  alias Jidoka.Storage.S3
  alias Jidoka.Storage.S3.Client.ExAws, as: S3Client

  setup do
    Mimic.verify_on_exit!()
  end

  test "the ExAws adapter accepts a concurrent bucket creation only if the bucket exists" do
    config = [region: "us-east-1"]

    Mimic.expect(ExAws, :request, fn %{http_method: :put, bucket: "jidoka"}, ^config ->
      {:error, {:http_error, 409, %{body: "conflict"}}}
    end)

    Mimic.expect(ExAws, :request, fn %{http_method: :head, bucket: "jidoka"}, ^config ->
      {:ok, %{status_code: 200}}
    end)

    assert :ok = S3Client.create_bucket(config, "jidoka", "us-east-1")

    Mimic.expect(ExAws, :request, fn %{http_method: :put}, ^config ->
      {:error, {:http_error, 409, %{body: "conflict"}}}
    end)

    Mimic.expect(ExAws, :request, fn %{http_method: :head}, ^config ->
      {:error, {:http_error, 404, [], "missing"}}
    end)

    assert {:error, {:http_error, 409, _response}} =
             S3Client.create_bucket(config, "jidoka", "us-east-1")
  end

  test "the ExAws adapter sends and reads the bucket encryption configuration" do
    Mimic.expect(ExAws, :request, fn operation, [] ->
      assert %{http_method: :put, resource: "encryption", bucket: "jidoka"} = operation
      assert operation.body =~ "<SSEAlgorithm>AES256</SSEAlgorithm>"
      assert operation.headers["content-md5"] == Base.encode64(:crypto.hash(:md5, operation.body))
      {:ok, %{status_code: 200}}
    end)

    assert :ok = S3Client.put_bucket_encryption([], "jidoka", :aes256)

    Mimic.expect(ExAws, :request, fn operation, [] ->
      assert %{http_method: :get, resource: "encryption", bucket: "jidoka"} = operation
      {:ok, %{body: "<SSEAlgorithm>AES256</SSEAlgorithm>"}}
    end)

    assert {:ok, :aes256} = S3Client.bucket_encryption([], "jidoka")

    Mimic.expect(ExAws, :request, fn %{resource: "encryption"}, [] ->
      {:error, {:http_error, 404, %{body: "missing"}}}
    end)

    assert {:ok, :none} = S3Client.bucket_encryption([], "jidoka")

    assert {:error, {:unsupported_encryption, :none}} =
             S3Client.put_bucket_encryption([], "jidoka", :none)
  end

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

  test "retries temporary bucket failures with the same config" do
    for failure <- [
          :econnrefused,
          %{reason: :timeout},
          {:error, {:http_error, 429, "rate limited"}},
          {:http_error, 503, [], "unavailable"}
        ] do
      attempts = sequence([{:error, failure}, true])

      assert :ok =
               S3.ensure_ready(options(bucket_exists: attempts, startup_attempts: 2))

      assert_received {:s3, :bucket_exists?, "jidoka"}
      assert_received {:s3, :bucket_exists?, "jidoka"}
      refute_received {:s3, :bucket_exists?, "jidoka"}
    end
  end

  test "rejects invalid configuration before checking the network" do
    for {key, value} <- [
          client: "not a module",
          client_config: :invalid,
          credentials: :invalid,
          bucket: "",
          region: nil,
          encryption: :none,
          startup_attempts: 0,
          startup_backoff_ms: -1
        ] do
      assert {:error, {:invalid_configuration, ^key}} = S3.ensure_ready(options([{key, value}]))
    end

    refute_received {:s3, :bucket_exists?, _bucket}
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
             S3Client.parse_encryption("<SSEAlgorithm>AES256</SSEAlgorithm>")

    assert {:ok, :aws_kms} =
             S3Client.parse_encryption("<s3:SSEAlgorithm>aws:kms</s3:SSEAlgorithm>")

    assert {:error, {:invalid_encryption_response, "<empty/>"}} =
             S3Client.parse_encryption("<empty/>")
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
