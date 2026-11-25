defmodule Jidoka.Vault do
  use Boundary, deps: []

  @moduledoc """
  Protects application secrets without depending on a storage implementation.

  The vault encrypts stored credentials and derives purpose-specific keys from
  its root key. A fixed context keeps each derived key separate.

  Version 1 ciphertext uses the historical `jidoka/provider-credential/v1`
  authenticated-data label. Keep this label for version 1 so existing
  ciphertext stays readable. A future neutral label needs a new ciphertext
  version and a compatible decrypt path.
  """

  use GenServer

  import Bitwise

  @aad "jidoka/provider-credential/v1"
  @key_bytes 32
  @nonce_bytes 12
  @tag_bytes 16
  @version 1
  @key_filename ".credential_vault_key"
  @authentication_tokens_context "jidoka/authentication/tokens/v1"
  @storage_target Application.compile_env(:jidoka, [:storage, :target], :server)

  @type key_purpose :: :authentication_tokens

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec encrypt!(binary()) :: binary()
  def encrypt!(plaintext) when is_binary(plaintext) do
    {:ok, ciphertext} = GenServer.call(__MODULE__, {:encrypt, plaintext})
    ciphertext
  end

  @spec decrypt!(binary()) :: binary()
  def decrypt!(ciphertext) when is_binary(ciphertext) do
    case GenServer.call(__MODULE__, {:decrypt, ciphertext}) do
      {:ok, plaintext} ->
        plaintext

      {:error, :authentication_failed} ->
        raise ArgumentError, "credential ciphertext authentication failed"

      {:error, :unsupported_ciphertext} ->
        raise ArgumentError, "unsupported credential ciphertext"
    end
  end

  @doc "Derives a stable, purpose-specific key from the vault root key."
  @spec derive_key!(key_purpose()) :: binary()
  def derive_key!(:authentication_tokens) do
    GenServer.call(__MODULE__, {:derive_key, :authentication_tokens})
  end

  @doc false
  @spec load_or_create_key(Path.t()) :: {:ok, binary()} | {:error, term()}
  def load_or_create_key(data_root) when is_binary(data_root) do
    with :ok <- File.mkdir_p(data_root),
         :ok <- restrict_permissions(data_root, 0o700) do
      path = Path.join(data_root, @key_filename)

      case File.read(path) do
        {:ok, encoded} -> decode_key(encoded)
        {:error, :enoent} -> create_key(path)
        {:error, reason} -> {:error, {:vault_key_read_failed, reason}}
      end
    else
      {:error, reason} -> {:error, {:vault_key_directory_failed, reason}}
    end
  end

  @doc false
  @spec key_path(Path.t()) :: Path.t()
  def key_path(data_root), do: Path.join(data_root, @key_filename)

  @impl true
  def init(opts) do
    case load_key(opts) do
      {:ok, key} -> {:ok, key}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call({:encrypt, plaintext}, _from, key) do
    nonce = :crypto.strong_rand_bytes(@nonce_bytes)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, plaintext, @aad, true)

    encrypted = <<@version, nonce::binary, tag::binary, ciphertext::binary>>
    {:reply, {:ok, encrypted}, key}
  end

  def handle_call(
        {:decrypt,
         <<@version, nonce::binary-size(@nonce_bytes), tag::binary-size(@tag_bytes),
           ciphertext::binary>>},
        _from,
        key
      ) do
    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           key,
           nonce,
           ciphertext,
           @aad,
           tag,
           false
         ) do
      :error -> {:reply, {:error, :authentication_failed}, key}
      plaintext -> {:reply, {:ok, plaintext}, key}
    end
  end

  def handle_call({:decrypt, _ciphertext}, _from, key) do
    {:reply, {:error, :unsupported_ciphertext}, key}
  end

  def handle_call({:derive_key, :authentication_tokens}, _from, key) do
    derived = :crypto.mac(:hmac, :sha256, key, @authentication_tokens_context)
    {:reply, derived, key}
  end

  defp load_key(opts) do
    with :missing <- key_from_config(opts) do
      case Keyword.get(opts, :target, @storage_target) do
        :desktop -> load_desktop_key(opts)
        :server -> {:error, :jidoka_vault_key_missing}
      end
    end
  end

  defp load_desktop_key(opts) do
    case :os.type() do
      {:unix, :darwin} -> {:error, :jidoka_keychain_key_missing}
      _type -> load_or_create_key(data_root(opts))
    end
  end

  defp key_from_config(opts) do
    configured =
      Keyword.get(opts, :key) ||
        Application.get_env(:jidoka, __MODULE__, [])[:key]

    case configured do
      key when is_binary(key) and byte_size(key) == @key_bytes -> {:ok, key}
      nil -> :missing
      _key -> {:error, :jidoka_vault_key_invalid}
    end
  end

  defp data_root(opts) do
    Keyword.get(opts, :data_root) ||
      Application.get_env(:jidoka, :data_root) ||
      Path.join(System.user_home!(), ".jido")
  end

  defp create_key(path) do
    key = :crypto.strong_rand_bytes(@key_bytes)
    encoded = Base.encode64(key)

    case File.open(path, [:write, :binary, :exclusive]) do
      {:ok, io} ->
        result = IO.binwrite(io, encoded)
        close_result = File.close(io)

        with :ok <- result,
             :ok <- close_result,
             :ok <- restrict_permissions(path, 0o600) do
          {:ok, key}
        else
          {:error, reason} -> {:error, {:vault_key_write_failed, reason}}
        end

      {:error, :eexist} ->
        with {:ok, encoded} <- File.read(path) do
          decode_key(encoded)
        end

      {:error, reason} ->
        {:error, {:vault_key_write_failed, reason}}
    end
  end

  defp decode_key(encoded) do
    with {:ok, key} <- Base.decode64(String.trim(encoded)),
         true <- byte_size(key) == @key_bytes do
      {:ok, key}
    else
      _error -> {:error, :jidoka_vault_key_invalid}
    end
  end

  defp restrict_permissions(path, mode) do
    case :os.type() do
      {:win32, _name} -> :ok
      _type -> File.chmod(path, mode &&& 0o777)
    end
  end
end
