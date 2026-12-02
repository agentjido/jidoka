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

  test "scans prefer valid Settings aliases and ignore malformed values" do
    assert :ok = Jidoka.Settings.put("models.fast", "invalid-model")
    assert :ok = Inference.configure_model("team-chat", "anthropic:claude-haiku-4-5")

    opts = [
      refresh?: false,
      provider_sources: %{},
      available_models: fn _opts -> ["openai:gpt-5-mini", "anthropic:claude-haiku-4-5"] end
    ]

    assert %{model: "anthropic:claude-haiku-4-5", reason: :configured_alias} =
             Inference.scan(opts).recommendation

    assert :ok = Inference.delete_model_alias("team-chat")

    assert %{model: "anthropic:claude-haiku-4-5", reason: :preferred_provider} =
             Inference.scan(opts).recommendation
  end

  test "scoped aliases override system aliases in reads and scan recommendations" do
    user_opts = [scope: {:user, "user-1"}]
    assert :ok = Inference.configure_model("quick-chat", "openai:gpt-5-mini")
    assert :ok = Inference.configure_model("quick-chat", "gpt-6-luna@openai", user_opts)

    assert {:ok, %{"quick-chat" => "openai:gpt-5-mini"}} = Inference.list_model_aliases()
    assert {:ok, %{"quick-chat" => "openai:gpt-6-luna"}} = Inference.list_model_aliases(user_opts)

    opts = [
      refresh?: false,
      provider_sources: %{},
      available_models: fn _opts ->
        ["anthropic:claude-haiku-4-5", "openai:gpt-5-mini", "openai:gpt-6-luna"]
      end
    ]

    assert %{model: "openai:gpt-6-luna", reason: :configured_alias} =
             Inference.scan(user_opts ++ opts).recommendation

    assert %{model: "openai:gpt-5-mini", reason: :configured_alias} =
             Inference.scan([scope: {:user, "user-2"}] ++ opts).recommendation

    assert :ok = Inference.delete_model_alias("quick-chat", user_opts)
    assert {:ok, %{"quick-chat" => "openai:gpt-5-mini"}} = Inference.list_model_aliases(user_opts)
  end
end
