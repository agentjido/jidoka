defmodule Jidoka.Runtime.Instances do
  @moduledoc false

  alias Jido.{Agent, Persistence}
  alias Jido.Codec.Term
  alias Jidoka.Agents
  alias Jidoka.Runtime.{Operations, Run, WorkStore}

  @instance Jidoka.Jido
  @states ~w(idle running waiting completed failed unknown)a
  @max_version 2_147_483_647

  # Only the first "instance:" is a prefix. The remaining key is opaque.
  # Authored Agent IDs cannot contain a colon. Other Address prefixes stay intact.
  @doc "Validates the caller key and adds the reserved instance prefix."
  def id(key) when is_binary(key) and byte_size(key) in 1..120 do
    if String.valid?(key) and Regex.match?(~r/\A[A-Za-z0-9][A-Za-z0-9_.:-]*\z/, key),
      do: {:ok, "instance:" <> key},
      else: {:error, :invalid_instance_key}
  end

  def id(_), do: {:error, :invalid_instance_key}

  @doc "Binds the Address to one saved definition revision and initial state."
  def create(address, definition, opts) do
    with true <- Keyword.keyword?(opts),
         {:ok, opts} <- Keyword.validate(opts, [:definition_version, state: %{}]),
         version when version in 1..@max_version <- opts[:definition_version],
         state when is_map(state) and not is_struct(state) <- opts[:state],
         true <- Term.valid?(state) do
      binding = %{
        agent_id: address.id,
        definition_id: definition,
        definition_version: version,
        binding_digest: digest(state)
      }

      with :ok <- bind(address, binding, state) do
        {:ok, Map.put(Map.delete(binding, :binding_digest), :address, address)}
      end
    else
      _ -> {:error, :invalid_instance_options}
    end
  end

  defp digest(state) do
    bytes = :erlang.term_to_binary(state, [:deterministic])
    Base.url_encode64(:crypto.hash(:sha256, bytes), padding: false)
  end

  defp bind(address, binding, state) do
    case WorkStore.get(address.id) do
      {:ok, row} ->
        if Map.take(row, Map.keys(binding)) == binding,
          do: :ok,
          else: {:error, :instance_conflict}

      {:error, :instance_not_found} ->
        with {:ok, _, definition} <- template(binding),
             :ok <- ensure_checkpoint(address, binding, definition, {:create, state}) do
          WorkStore.bind(binding)
        end

      error ->
        error
    end
  end

  defp template(binding) do
    with {:ok, revision, definition} <-
           Agents.instance_revision(binding.definition_id, binding.definition_version) do
      metadata =
        Map.merge(definition.metadata, %{
          "jidoka_runtime_definition_version" => revision.definition_version,
          "jidoka_runtime_definition_id" => revision.id,
          "jidoka_runtime_binding" => binding.binding_digest
        })

      {:ok, revision, %{definition | module: definition.module || Agent, metadata: metadata}}
    end
  end

  # An interrupted create can leave a checkpoint without its index entry.
  # Only an exact retry can adopt it. Execution never creates, replaces or
  # upgrades an existing instance's checkpoint.
  defp ensure_checkpoint(address, binding, definition, mode) do
    case Persistence.load_agent_with_revision(@instance, definition.module, address.id,
           instance: @instance,
           partition: address.partition
         ) do
      {:ok, saved, _revision} ->
        cond do
          Agent.definition(saved) == definition -> :ok
          match?({:create, _}, mode) -> {:error, :instance_conflict}
          true -> incompatible(binding)
        end

      {:error, :not_found} when is_tuple(mode) ->
        {:create, state} = mode

        with {:ok, ^address} <- Jido.create_agent(@instance, address, definition, state: state),
             do: :ok

      {:error, :not_found} ->
        {:error, :instance_checkpoint_missing}

      {:error, %{code: _}} ->
        incompatible(binding)

      error ->
        error
    end
  end

  defp incompatible(row),
    do: {:error, {:incompatible_definition, row.definition_id, row.definition_version}}

  @doc "Checks both the catalog revision and the existing checkpoint without upgrading either."
  def load(address) do
    with {:ok, row} <- get_binding(address.id),
         {:ok, revision, definition} <- template(row),
         :ok <- ensure_checkpoint(address, row, definition, :verify) do
      {:ok, revision, definition}
    end
  end

  @doc "Checks the saved route before asking Jido to activate the instance."
  def activate(address, signal, opts) do
    with {:ok, revision, definition} <- load(address),
         :ok <- Run.check_route(definition, signal, opts),
         {:ok, worker} <- Jido.activate_agent(@instance, address) do
      {:ok, worker, revision}
    end
  end

  @doc "Checks the pinned implementation before a guarded reply can activate an instance."
  def verify(%{id: "instance:" <> _} = address) do
    with {:ok, _, _} <- load(address), do: :ok
  end

  def verify(_address), do: :ok

  defp get_binding("instance:" <> key = id) do
    with {:ok, ^id} <- id(key),
         {:ok, row} <- WorkStore.get(id) do
      if row.binding_digest, do: {:ok, row}, else: {:error, :instance_not_found}
    end
  end

  defp get_binding(_), do: {:error, :instance_not_found}

  @doc "Reads one binding and its work state without activating the Agent."
  def get(id) do
    with {:ok, row} <- get_binding(id), do: {:ok, Operations.observe(row)}
  end

  @doc "Returns a page of instance metadata in ascending Agent ID order."
  def list(opts) do
    with true <- Keyword.keyword?(opts),
         {:ok, fields} <-
           Keyword.validate(opts, [
             :definition_id,
             :definition_version,
             :work_state,
             after: "",
             limit: 25
           ]),
         true <- valid_filters?(fields) do
      filters =
        fields
        |> Keyword.take([:definition_id, :definition_version])
        |> Keyword.reject(fn {_, value} -> is_nil(value) end)

      page(filters, fields[:work_state], fields[:after], fields[:limit], [])
    else
      _ -> {:error, :invalid_instance_page}
    end
  end

  defp valid_filters?(fields) do
    cursor = fields[:after]
    version = fields[:definition_version]
    definition = fields[:definition_id]

    fields[:limit] in 1..100 and (is_nil(version) or version in 1..@max_version) and
      (is_nil(definition) or valid_definition?(definition)) and
      (is_nil(fields[:work_state]) or fields[:work_state] in @states) and valid_cursor?(cursor)
  end

  defp valid_definition?(id), do: is_binary(id) and byte_size(id) in 1..64 and String.valid?(id)

  defp valid_cursor?(""), do: true
  defp valid_cursor?("instance:" <> key), do: match?({:ok, _}, id(key))
  defp valid_cursor?(_), do: false

  # A timer can finish after the last host call. Check open rows against
  # Jido before applying the state filter and advancing the keyset cursor.
  defp page(filters, state, cursor, limit, acc) do
    batch = limit + 1

    with {:ok, rows} <- WorkStore.instances(filters, state, cursor, batch) do
      views =
        for row <- rows,
            view = Operations.observe(row),
            is_nil(state) or view.work_state == state,
            do: view

      matches = acc ++ views

      cond do
        length(matches) > limit ->
          items = Enum.take(matches, limit)
          {:ok, %{instances: items, next: List.last(items).agent_id}}

        length(rows) < batch ->
          {:ok, %{instances: matches, next: nil}}

        true ->
          page(filters, state, List.last(rows).agent_id, limit, matches)
      end
    end
  end
end
