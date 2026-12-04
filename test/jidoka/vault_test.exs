defmodule Jidoka.VaultTest do
  use ExUnit.Case, async: false

  import Bitwise

  alias Jidoka.Vault

  @moduletag :unit

  setup do
    unless Process.whereis(Vault) do
      start_supervised!({Vault, key: :binary.copy(<<1>>, 32)})
    end

    :ok
  end

  test "the vault rejects modified ciphertext and stays available" do
    token_key = Vault.derive_key!(:authentication_tokens)
    assert byte_size(token_key) == 32
    assert Vault.derive_key!(:authentication_tokens) == token_key

    ciphertext = Vault.encrypt!("sensitive value")
    refute Vault.encrypt!("sensitive value") == ciphertext
    last = byte_size(ciphertext) - 1
    <<prefix::binary-size(^last), byte>> = ciphertext
    modified = prefix <> <<bxor(byte, 1)>>

    assert_raise ArgumentError, "credential ciphertext authentication failed", fn ->
      Vault.decrypt!(modified)
    end

    assert Vault.decrypt!(Vault.encrypt!("next value")) == "next value"
  end

  @tag :tmp_dir
  test "creates one reusable user-only file vault key", %{tmp_dir: data_root} do
    assert {:ok, key} = Vault.load_or_create_key(data_root)
    assert byte_size(key) == 32
    assert {:ok, ^key} = Vault.load_or_create_key(data_root)

    if :os.type() != {:win32, :nt} do
      assert {:ok, stat} = File.stat(Vault.key_path(data_root))
      assert band(stat.mode, 0o777) == 0o600
    end
  end

  test "loads the vault key from runtime configuration" do
    key = :crypto.strong_rand_bytes(32)

    assert {:ok, ^key} = Vault.init(target: :desktop, key: key)
  end

  test "rejects unsupported ciphertext and invalid vault keys" do
    assert_raise ArgumentError, "unsupported credential ciphertext", fn ->
      Vault.decrypt!(<<0, 1, 2>>)
    end

    assert {:stop, :jidoka_vault_key_invalid} = Vault.init(key: "too short")

    original_config = Application.get_env(:jidoka, Vault)
    Application.delete_env(:jidoka, Vault)

    on_exit(fn ->
      if original_config,
        do: Application.put_env(:jidoka, Vault, original_config),
        else: Application.delete_env(:jidoka, Vault)
    end)

    assert {:stop, :jidoka_vault_key_missing} = Vault.init(target: :server)
  end

  @tag :tmp_dir
  test "rejects an invalid key file and an unusable data root", %{tmp_dir: root} do
    File.write!(Vault.key_path(root), "not a vault key")
    assert {:error, :jidoka_vault_key_invalid} = Vault.load_or_create_key(root)

    root_file = Path.join(root, "not-a-directory")
    File.write!(root_file, "not a directory")

    assert {:error, {:vault_key_directory_failed, _reason}} =
             Vault.load_or_create_key(root_file)
  end

  test "requires the menu app to supply the Keychain key on macOS" do
    if :os.type() == {:unix, :darwin} do
      original_config = Application.get_env(:jidoka, Vault)

      Application.delete_env(:jidoka, Vault)

      on_exit(fn ->
        if original_config,
          do: Application.put_env(:jidoka, Vault, original_config),
          else: Application.delete_env(:jidoka, Vault)
      end)

      assert {:stop, :jidoka_keychain_key_missing} = Vault.init(target: :desktop)
    end
  end
end
