defmodule Jidoka.Inference.OwnerConnectionUnitTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Jidoka.Accounts.User
  alias Jidoka.Inference
  alias Jidoka.Inference.{Connection, Credentials.Account}

  @moduletag :unit
  @owner %User{id: "owner", node_owner: true}
  @model "openai:gpt-5-mini"
  @id "owner:00000000-0000-4000-8000-000000000000"
  @attrs %{"name" => "Work", "model" => @model, "api_key" => "test-key"}
  @record %Account{id: @id, name: "Work", model: @model}
  @summary %{id: @id, name: "Work", model: @model}

  setup do
    stub(Jidoka.Accounts, :owner, fn -> {:ok, @owner} end)
    :ok
  end

  test "management requires the current node owner" do
    for actor <- [nil, %{@owner | node_owner: false}, %{@owner | id: "previous"}] do
      assert {:error, :forbidden} = Jidoka.inference_connections(actor)
      assert {:error, :forbidden} = Jidoka.create_inference_connection(actor, @attrs)
      assert {:error, :forbidden} = Jidoka.rotate_inference_connection(actor, @id, "new")
      assert {:error, :forbidden} = Jidoka.revoke_inference_connection(actor, @id)

      assert {:error, :forbidden} =
               Jidoka.revise_agent_fields(actor, "scout", 1, %{"inference_connection_id" => @id})
    end
  end

  test "account management accepts a qualified model and returns only public fields" do
    for attrs <- [
          %{},
          %{@attrs | "api_key" => " "},
          %{@attrs | "name" => ""},
          %{@attrs | "model" => "invalid"}
        ] do
      assert {:error, :invalid_inference_connection} =
               Jidoka.create_inference_connection(@owner, attrs)
    end

    expect(Ash, :create, fn Account,
                            %{id: "owner:" <> _, model: @model, api_key: "test-key"},
                            _ ->
      {:ok, @record}
    end)

    expect(Ash, :read, fn Account, _ -> {:ok, [@record]} end)
    stub(Ash, :get, fn Account, @id, _ -> {:ok, @record} end)
    expect(Ash, :update, fn @record, %{api_key: "new"}, _ -> {:ok, @record} end)
    expect(Ash, :destroy, fn @record, _ -> :ok end)
    assert {:ok, @summary} = Jidoka.create_inference_connection(@owner, @attrs)
    assert {:ok, [@summary]} = Jidoka.inference_connections(@owner)

    assert {:error, :invalid_inference_connection} =
             Jidoka.rotate_inference_connection(@owner, @id, " ")

    assert {:ok, @summary} = Jidoka.rotate_inference_connection(@owner, @id, "new")
    assert :ok = Jidoka.revoke_inference_connection(@owner, @id)
  end

  test "owner references cannot override host grants or select another model or endpoint" do
    JidokaTest.InferenceStream.install_connections!()
    stub(Ash, :get, fn Account, @id, _ -> {:ok, @record} end)
    stub(Ash, :load, fn @record, :api_key, _ -> {:ok, %{@record | api_key: "rotated"}} end)
    assert {:ok, nil} = Inference.selection("scout", "")
    assert {:ok, :keep} = Inference.selection("scout", :keep)
    assert {:ok, @summary} = Inference.selection("scout", @id)
    assert {:error, :inference_connection_denied} = Inference.selection("ai-session", @id)
    assert {:error, :inference_connection_unavailable} = Inference.selection("scout", "work")

    assert {:error, :inference_connection_unavailable} =
             Inference.bind_context("ai-session", 1, %{}, @id)

    assert {:ok, %{jido_ai_inference_binding: ref}} = Inference.bind_context("scout", 1, %{}, @id)
    assert ref == {@id, 1}
    assert {:ok, [api_key: "rotated"]} = Connection.options(ref, @model, [])
    assert {:error, :inference_connection_denied} = Connection.options(ref, "openai:other", [])

    assert {:error, :inference_connection_denied} =
             Connection.options(ref, @model, base_url: "invalid")

    assert {:error, :inference_connection_unavailable} = Connection.options({@id, 2}, @model, [])
    Application.put_env(:jidoka, :inference_bindings, %{"scout" => %{1 => ref}})
    assert {:error, :inference_connection_denied} = Inference.bind_context("scout", 1, %{})
  end

  test "storage errors do not expose an Ash error or key" do
    stub(Ash, :get, fn Account, @id, _ -> {:error, "test-key"} end)
    stub(Ash, :read, fn Account, _ -> {:error, "test-key"} end)
    stub(Ash, :create, fn Account, _, _ -> {:error, "test-key"} end)

    for result <- [
          Jidoka.inference_connections(@owner),
          Jidoka.create_inference_connection(@owner, @attrs),
          Jidoka.rotate_inference_connection(@owner, @id, "new"),
          Jidoka.revoke_inference_connection(@owner, @id),
          Inference.selection("scout", @id),
          Inference.bind_context("scout", 1, %{}, @id)
        ] do
      assert {:error, :inference_connection_unavailable} = result
    end
  end
end
