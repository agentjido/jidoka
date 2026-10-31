defmodule Jidoka.Inference.ConfigurationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Inference.{Configuration, Selection}

  test "default APIs combine configured aliases and persistent settings" do
    original_aliases = Application.get_env(:jido_ai, :model_aliases)

    on_exit(fn ->
      if is_nil(original_aliases),
        do: Application.delete_env(:jido_ai, :model_aliases),
        else: Application.put_env(:jido_ai, :model_aliases, original_aliases)
    end)

    Application.put_env(:jido_ai, :model_aliases, %{
      123 => "openai:ignored",
      default: "openai:gpt-6-luna",
      invalid: :not_a_model
    })

    assert Configuration.models()["default"] == "openai:gpt-6-luna"
    assert {:ok, "openai:gpt-6-luna"} = Configuration.fetch(:default)
    assert :ok = Configuration.put(:capable, "openai:gpt-6.1-terra")
    assert {:error, :invalid_model} = Configuration.put(:capable, :invalid)

    assert {:error, :model_unavailable} =
             Selection.put(:default, "provider-that-does-not-exist:model")
  end
end
