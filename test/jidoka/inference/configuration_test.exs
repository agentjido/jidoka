defmodule Jidoka.Inference.ConfigurationTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Inference

  @model "ollama:installation-specific:latest"

  test "stores multiple aliases for canonical models in Settings" do
    assert {:ok, %{}} = Inference.list_model_aliases()
    assert :ok = Inference.configure_model("quick-chat", @model)
    assert :ok = Inference.configure_model("search", "text-embedding-3-small@openai")

    assert {:ok, @model} = Jidoka.Settings.get("models.quick-chat")

    assert {:ok, %{"quick-chat" => @model, "search" => "openai:text-embedding-3-small"}} =
             Inference.list_model_aliases()

    assert {:error, :invalid_model} = Inference.configure_model("search", :invalid)

    assert {:error, :invalid_model} =
             Inference.configure_model("search", "unknown_provider:model")

    assert :ok = Inference.delete_model_alias("quick-chat")
    assert {:ok, %{"search" => "openai:text-embedding-3-small"}} = Inference.list_model_aliases()
  end

  test "stores and deletes scoped model aliases independently" do
    user_opts = [scope: {:user, "user-1"}]
    assert :ok = Inference.configure_model("quick-chat", "openai:gpt-5-mini")
    assert :ok = Inference.configure_model("quick-chat", "gpt-6-luna@openai", user_opts)

    assert {:ok, %{"quick-chat" => "openai:gpt-5-mini"}} = Inference.list_model_aliases()
    assert {:ok, %{"quick-chat" => "openai:gpt-6-luna"}} = Inference.list_model_aliases(user_opts)

    assert :ok = Inference.delete_model_alias("quick-chat", user_opts)
    assert {:ok, %{"quick-chat" => "openai:gpt-5-mini"}} = Inference.list_model_aliases(user_opts)
  end
end
