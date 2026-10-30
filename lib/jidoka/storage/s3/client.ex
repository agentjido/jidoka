defmodule Jidoka.Storage.S3.Client do
  @moduledoc false

  @type config :: keyword()
  @type encryption :: :aes256 | :aws_kms | :none

  @callback bucket_exists?(config(), String.t()) ::
              {:ok, boolean()} | {:error, term()}

  @callback create_bucket(config(), String.t(), String.t()) ::
              :ok | {:error, term()}

  @callback put_bucket_encryption(config(), String.t(), encryption()) ::
              :ok | {:error, term()}

  @callback bucket_encryption(config(), String.t()) ::
              {:ok, encryption()} | {:error, term()}
end
