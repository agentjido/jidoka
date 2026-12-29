defmodule Jidoka.Inference.CredentialsUnitTest do
  # Tests set provider keys in the OS environment, which other inference
  # modules read, so this module cannot run concurrently with them.
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Inference
  alias Jidoka.Inference.{Catalog, Credentials}
  alias Jidoka.Inference.Credentials.{Domain, ProviderCredential}

  @moduletag :unit
  @model "openai:gpt-5-mini"

  setup do
    stub(Ash, :read, fn ProviderCredential, _opts -> {:ok, []} end)

    adapter_names = ReqLLM.Providers.list() |> Enum.map(&ReqLLM.Providers.get_env_key/1)

    gateway_names =
      Enum.flat_map(Catalog.gateway_providers(), fn {_id, names, _models} -> names end)

    names = (adapter_names ++ gateway_names) |> Enum.filter(&is_binary/1) |> Enum.uniq()

    previous = Map.new(names, &{&1, System.get_env(&1)})
    Enum.each(names, &System.delete_env/1)

    on_exit(fn ->
      Enum.each(previous, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end)

    :ok
  end

  test "reports unavailable storage without downgrading configured environment keys" do
    System.put_env("OPENAI_API_KEY", "fixture-environment")
    stub(Ash, :read, fn ProviderCredential, _opts -> {:error, :offline} end)

    statuses = Map.new(Jidoka.inference_provider_statuses(), &{&1.id, &1})
    assert %{env_var: "OPENAI_API_KEY", source: :environment} = statuses.openai
    assert %{source: :unknown} = statuses.groq
    assert %{source: :unknown} = statuses.vllm
    assert %{openai: :environment} = Credentials.configured_sources()
    refute inspect(statuses) =~ "fixture-environment"
  end

  test "keeps request overrides and safely falls back if a saved key cannot be loaded" do
    credential = %ProviderCredential{provider: :openai}
    stub(Ash, :get, fn _resource, _id, _opts -> flunk("request override read the vault") end)

    assert Credentials.request_options(@model, api_key: "explicit-fixture") == [
             api_key: "explicit-fixture"
           ]

    assert Credentials.request_options({:openai, "gpt-5-mini", [api_key: "tuple-fixture"]}, []) ==
             []

    expect(Ash, :get, fn ProviderCredential, :openai, opts ->
      assert opts[:not_found_error?] == false
      {:ok, credential}
    end)

    expect(Ash, :load, fn ^credential, :api_key, [domain: Domain] ->
      {:error, :vault_unavailable}
    end)

    assert Credentials.request_options(@model, []) == []

    expect(Ash, :get, fn ProviderCredential, :openai, _opts -> {:ok, credential} end)

    expect(Ash, :load, fn ^credential, :api_key, [domain: Domain] ->
      {:ok, %{credential | api_key: "fixture-saved"}}
    end)

    assert Credentials.request_options(@model, timeout: 5) == [
             api_key: "fixture-saved",
             timeout: 5
           ]
  end

  test "imports trimmed keys in provider order and reports which writes succeeded" do
    System.put_env("ANTHROPIC_API_KEY", "  fixture-first  ")
    System.put_env("GROQ_API_KEY", "fixture-second")
    System.put_env("OPENAI_API_KEY", "fixture-last")

    expect(Ash, :create, fn changeset, opts ->
      assert changeset.attributes.provider == :anthropic
      assert Ash.Changeset.get_argument(changeset, :api_key) == "fixture-first"
      assert opts[:domain] == Domain
      {:ok, %ProviderCredential{provider: :anthropic}}
    end)

    expect(Ash, :create, fn changeset, _opts ->
      assert changeset.attributes.provider == :groq
      {:error, :store_unavailable}
    end)

    assert Jidoka.import_inference_environment_credentials() ==
             {:error, {:import_failed, :groq, :store_unavailable, [:anthropic]}}
  end

  test "validates writes and makes deletion of an absent key idempotent" do
    assert Jidoka.put_inference_provider_credential("openai", "  ") == {:error, :empty_api_key}
    assert Jidoka.put_inference_provider_credential("openai", nil) == {:error, :invalid_api_key}

    assert Jidoka.put_inference_provider_credential("unsupported", "fixture") ==
             {:error, :unsupported_provider}

    assert Jidoka.delete_inference_provider_credential(:openai) == {:error, :unsupported_provider}

    expect(Ash, :get, fn ProviderCredential, :openai, _opts -> {:ok, nil} end)
    expect(Ash, :get, fn ProviderCredential, :openai, _opts -> {:error, :offline} end)
    assert Jidoka.delete_inference_provider_credential("openai") == :ok
    assert Jidoka.delete_inference_provider_credential("openai") == {:error, :offline}
  end

  test "stops a startup key check when a saved value cannot be read" do
    first = %ProviderCredential{provider: :openai}
    second = %ProviderCredential{provider: :groq}
    expect(Ash, :read, fn ProviderCredential, _opts -> {:ok, [first, second]} end)
    expect(Ash, :load, fn ^first, :api_key, [domain: Domain] -> {:error, :vault_unavailable} end)

    assert Inference.sync_credentials() == {:error, :vault_unavailable}
  end
end
