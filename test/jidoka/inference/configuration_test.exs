defmodule Jidoka.Inference.ConfigurationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Inference.{Configuration, Selection}

  test "default APIs combine configured aliases and persistent settings" do
    original_config = Application.get_env(:jidoka, Jidoka.Inference, [])

    on_exit(fn ->
      Application.put_env(:jidoka, Jidoka.Inference, original_config)
    end)

    Application.put_env(
      :jidoka,
      Jidoka.Inference,
      Keyword.put(original_config, :aliases, %{
        123 => "openai:ignored",
        default: "openai:gpt-6-luna",
        invalid: :not_a_model
      })
    )

    assert Configuration.models()["default"] == "openai:gpt-6-luna"
    assert {:ok, "openai:gpt-6-luna"} = Configuration.fetch(:default)
    assert :ok = Configuration.put(:capable, "openai:gpt-6.1-terra")
    assert {:error, :invalid_model} = Configuration.put(:capable, :invalid)

    assert {:error, :invalid_model} =
             Selection.put(:default, "provider-that-does-not-exist:model")
  end

  test "scoped Settings values override system aliases and use canonical LLMDB references" do
    assert :ok = Configuration.put(:fast, "openai:gpt-5-mini")
    assert :ok = Configuration.put(:fast, "gpt-6-luna@openai", scope: {:user, "user-1"})

    assert {:ok, "openai:gpt-5-mini"} = Configuration.fetch(:fast)

    assert {:ok, "openai:gpt-6-luna"} =
             Configuration.fetch(:fast, scope: {:user, "user-1"})
  end
end
