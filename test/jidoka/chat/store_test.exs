defmodule Jidoka.Chat.StoreTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :unit

  alias Jidoka.Chat.{AgentBinding, Domain, Store}

  test "returns active room bindings in Agent order and preserves an empty result" do
    first = %AgentBinding{id: "1", room_id: "review", agent_id: "alpha", status: :active}
    second = %AgentBinding{id: "2", room_id: "review", agent_id: "beta", status: :active}

    expect(Ash, :read, fn query, opts ->
      assert %Ash.Query{resource: AgentBinding, sort: [agent_id: :asc, id: :asc]} = query
      assert opts == [domain: Domain, authorize?: false]
      {:ok, [first, second]}
    end)

    assert {:ok, [^first, ^second]} = Store.list_bindings("review")

    expect(Ash, :read, fn %Ash.Query{resource: AgentBinding}, _opts -> {:ok, []} end)
    assert {:ok, []} = Store.list_bindings("empty")
  end

  test "a missing or inactive binding does not authorize an Agent" do
    for {reply, expected} <- [
          {nil, false},
          {%AgentBinding{status: :inactive}, false},
          {%AgentBinding{status: :active}, true}
        ] do
      expect(Ash, :read_one, fn %Ash.Query{resource: AgentBinding}, opts ->
        assert opts == [domain: Domain, authorize?: false]
        {:ok, reply}
      end)

      assert {:ok, ^expected} = Store.active_agent?("review", "alpha")
    end
  end

  test "creates a binding once and rejects a replay that changes its policy" do
    attrs = %{
      id: "binding",
      room_id: "review",
      agent_id: "alpha",
      participant_ref: %{"id" => "alpha"},
      response_policy: :mentioned,
      status: :active
    }

    binding = struct!(AgentBinding, attrs)
    expect(Ash, :read_one, fn %Ash.Query{resource: AgentBinding}, _opts -> {:ok, nil} end)

    expect(Ash, :create, fn changeset, opts ->
      assert %Ash.Changeset{resource: AgentBinding, attributes: ^attrs, valid?: true} = changeset
      assert opts == [domain: Domain, authorize?: false]
      {:ok, binding}
    end)

    assert {:ok, ^binding} = Store.create_binding(attrs)

    expect(Ash, :read_one, 2, fn %Ash.Query{resource: AgentBinding}, _opts -> {:ok, binding} end)
    assert {:ok, ^binding} = Store.create_binding(%{attrs | id: "ignored-on-replay"})
    assert {:error, :storage_conflict} = Store.create_binding(%{attrs | response_policy: :always})
  end

  test "compares complete active sets independently of the requested order" do
    first = %AgentBinding{agent_id: "alpha", status: :active}
    second = %AgentBinding{agent_id: "beta", status: :active}
    removed = %AgentBinding{agent_id: "beta", status: :removed}

    for {stored, requested, result} <- [
          {[], ["alpha"], :ok},
          {[first, second], ["beta", "alpha"], :ok},
          {[first, second], ["alpha"], {:error, :storage_conflict}},
          {[first, removed], ["alpha"], {:error, :storage_conflict}}
        ] do
      expect(Ash, :read, fn %Ash.Query{resource: AgentBinding}, _opts -> {:ok, stored} end)
      assert Store.validate_binding_set("review", requested) == result
    end
  end

  test "requests a write lock for binding updates on the Server target" do
    binding = %AgentBinding{id: "binding"}

    for result <- [{:ok, binding}, {:ok, nil}, {:error, :not_available}] do
      expect(Ash, :get, fn AgentBinding, "binding", opts ->
        expected_lock = if Jidoka.Storage.target() == :server, do: "FOR UPDATE"
        assert opts[:lock] == expected_lock
        assert opts[:not_found_error?] == false
        result
      end)

      case result do
        {:ok, ^binding} ->
          assert {:ok, ^binding} = Store.get_binding_for_update("binding")

        {:ok, nil} ->
          assert {:error, :binding_not_found} = Store.get_binding_for_update("binding")

        {:error, _} ->
          assert {:error, :chat_storage_error} = Store.get_binding_for_update("binding")
      end
    end
  end

  test "removes all bindings for the specified Agent and stops on a write failure" do
    first = %AgentBinding{id: "first"}
    second = %AgentBinding{id: "second"}

    for {results, expected} <- [
          {[:ok, {:ok, second}], :ok},
          {[{:error, :locked}], {:error, :chat_storage_error}}
        ] do
      expect(Ash, :transact, fn [AgentBinding], body ->
        case body.() do
          :ok -> {:ok, :ok}
          {:error, _reason} = error -> error
        end
      end)

      expect(Ash, :read, fn %Ash.Query{resource: AgentBinding, filter: filter}, _opts ->
        assert inspect(filter) =~ ~s(agent_id == "alpha")
        {:ok, [first, second]}
      end)

      for {binding, result} <- Enum.zip([first, second], results) do
        expect(Ash, :destroy, fn ^binding, [domain: Domain, authorize?: false] -> result end)
      end

      assert Store.destroy_for_agent("alpha") == expected
    end

    assert {:error, :invalid_agent_identity} = Store.destroy_for_agent(nil)
  end

  test "hides persistence errors on room access and listing" do
    expect(Ash, :read_one, fn %Ash.Query{resource: AgentBinding}, _opts ->
      {:error, :database_unavailable}
    end)

    expect(Ash, :read, fn %Ash.Query{resource: AgentBinding}, _opts ->
      {:error, :database_unavailable}
    end)

    assert {:error, :chat_storage_error} = Store.active_agent?("review", "alpha")
    assert {:error, :chat_storage_error} = Store.list_bindings("review")
  end
end
