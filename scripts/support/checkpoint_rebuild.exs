defmodule JidokaCheckpointRebuild do
  @moduledoc """
  Offline maintenance for the two checkpoints from the 2026-11-14 rebuild test.

  This operator tool is outside the running application. It uses public Jido
  persistence operations. It does not replace snapshot references or write
  database bytes. Export must run with the original verified compiled code.
  """

  alias Jido.{Agent, Persistence}
  alias Jido.Agent.Address

  @source_core "05723b96c6ead47dec04fe69b1c34ad62f999c54"
  @target_core "047bf746330a2fbe7c3b25c045552e0303c97eaf"

  def addresses do
    [
      Address.new!(namespace: "jidoka/primary", id: "jido"),
      Address.new!(namespace: "jidoka/primary", partition: "chat", id: "room_onboarding")
    ]
  end

  def settled?(nil), do: true
  def settled?(%{status: status}), do: status in [:completed, :failed, :cancelled]
  def settled?(_turn), do: false

  def digest(value), do: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
  def hex_digest(value), do: value |> digest() |> Base.encode16(case: :lower)

  def prepare(entry, definition) do
    cond do
      not settled?(entry.server_turn) ->
        {:error, :turn_in_flight}

      not is_integer(entry.revision) or entry.revision < 0 or
        not is_integer(entry.agent_revision) or entry.agent_revision < 0 ->
        {:error, :invalid_revision}

      entry.agent.id != entry.address.id ->
        {:error, :identity_conflict}

      canonical(Agent.definition(entry.agent)) !== canonical(definition) ->
        {:error, :definition_conflict}

      true ->
        with {:ok, candidate} <-
               Agent.instantiate(definition, id: entry.agent.id, state: entry.agent.state),
             true <- candidate.state === entry.agent.state do
          {:ok, Map.put(entry, :candidate, candidate)}
        else
          false -> {:error, :state_changed}
          error -> error
        end
    end
  end

  def save(entry, source \\ Jidoka.Jido) do
    if settled?(entry.server_turn) do
      Persistence.save_agent(source, entry.candidate,
        namespace: entry.address.namespace,
        partition: entry.address.partition,
        revision: entry.revision + 1,
        expected_revision: entry.revision,
        agent_revision: entry.agent_revision,
        server_turn: entry.server_turn,
        reason: :artifact_recompile
      )
    else
      {:error, :turn_in_flight}
    end
  end

  def canonical(value), do: apply(Jido.Joi, :canonicalize, [value])

  def core_revision do
    {sha, 0} = System.cmd("git", ["-C", "deps/jido", "rev-parse", "HEAD"])
    {_, 0} = System.cmd("git", ["-C", "deps/jido", "diff", "--exit-code", "HEAD", "--"])
    String.trim(sha)
  end

  def assert_offline! do
    [] = Jido.list_agents(Jidoka.Jido)

    case :gen_tcp.connect(~c"127.0.0.1", 4002, [:binary, active: false], 500) do
      {:error, :econnrefused} ->
        :ok

      {:ok, socket} ->
        :gen_tcp.close(socket)
        raise "Stop the server on port 4002 first"

      _ ->
        raise "Cannot prove that port 4002 is stopped"
    end
  end

  def records! do
    {:ok, records} = Jidoka.Storage.checkpoint_records()
    records = Enum.filter(records, &String.starts_with?(&1.key, "jido:agent:v3:"))
    expected = addresses() |> Enum.map(&Persistence.agent_key/1) |> Enum.sort()
    ^expected = records |> Enum.map(& &1.key) |> Enum.sort()
    Map.new(records, &{&1.key, &1})
  end

  def export!(path) do
    @source_core = core_revision()
    assert_offline!()
    records = records!()

    entries =
      Enum.map(addresses(), fn address ->
        {:ok, agent, revision, agent_revision, turn} =
          Persistence.load_agent_address(Jidoka.Jido, address)

        true = settled?(turn)
        {:ok, snapshot} = Persistence.snapshot(agent)
        record = Map.fetch!(records, Persistence.agent_key(address))

        %{
          address: address,
          agent: agent,
          revision: revision,
          agent_revision: agent_revision,
          server_turn: turn,
          record_digest: digest(record.value),
          references: snapshot.references
        }
      end)

    write_new!(path, %{format: 1, source_core: @source_core, checkpoints: entries})
    report(entries)
  end

  def current_definition!(%{address: %{partition: nil, id: "jido"}}) do
    {:ok, view} = Jidoka.get_agent("jido")
    {:ok, definition} = Jidoka.Capabilities.decode_agent(view.stored.document["definition"])
    definition
  end

  def current_definition!(%{address: %{partition: "chat", id: "room_onboarding"}}),
    do: Agent.definition(Jidoka.Chat.LocalRoom)

  def plan!(export_path, plan_path, target_core) do
    ^target_core = core_revision()
    @target_core = target_core
    assert_offline!()
    %{format: 1, source_core: @source_core, checkpoints: entries} = read!(export_path)
    verify_records!(entries)

    plans =
      Enum.map(entries, fn entry ->
        {:ok, planned} = prepare(entry, current_definition!(entry))
        {:ok, snapshot} = Persistence.snapshot(planned.candidate)
        true = Enum.sort(Map.keys(entry.references)) == Enum.sort(Map.keys(snapshot.references))
        Map.put(planned, :target_references, snapshot.references)
      end)

    plan = %{format: 1, source_core: @source_core, target_core: target_core, checkpoints: plans}
    write_new!(plan_path, plan)
    report(plans)
    IO.puts("Review digest: " <> hex_digest(plan))
  end

  def apply!(path, review_digest) do
    plan =
      %{format: 1, source_core: @source_core, target_core: target_core, checkpoints: entries} =
      read!(path)

    ^review_digest = hex_digest(plan)
    @target_core = target_core
    ^target_core = core_revision()
    assert_offline!()
    verify_records!(entries)

    # Validate every candidate before the first write. Every write also uses CAS.
    Enum.each(entries, fn entry ->
      {:ok, checked} = prepare(entry, current_definition!(entry))
      true = checked.candidate === entry.candidate
      {:ok, snapshot} = Persistence.snapshot(entry.candidate)
      true = snapshot.references === entry.target_references
    end)

    Enum.each(entries, fn entry ->
      assert_offline!()
      :ok = save(entry)

      {:ok, restored, rev, agent_rev, turn} =
        Persistence.load_agent_address(Jidoka.Jido, entry.address)

      true = restored === entry.candidate
      true = rev == entry.revision + 1 and agent_rev == entry.agent_revision
      true = turn === entry.server_turn
    end)

    IO.puts(
      "Recompiled both checkpoints through public persistence with state and settled metadata preserved."
    )
  end

  def verify!(path, review_digest) do
    plan =
      %{format: 1, source_core: @source_core, target_core: target_core, checkpoints: entries} =
      read!(path)

    ^review_digest = hex_digest(plan)
    @target_core = target_core
    ^target_core = core_revision()
    assert_offline!()
    _ = records!()

    Enum.each(entries, fn entry ->
      {:ok, restored, rev, agent_rev, turn} =
        Persistence.load_agent_address(Jidoka.Jido, entry.address)

      true = restored === entry.candidate
      true = restored.state === entry.agent.state
      true = rev == entry.revision + 1 and agent_rev == entry.agent_revision
      true = turn === entry.server_turn

      IO.inspect(%{
        id: entry.address.id,
        partition: entry.address.partition,
        durable_revision: rev,
        agent_revision: agent_rev,
        state_digest: hex_digest(restored.state),
        turn_status: turn && turn.status
      })
    end)

    IO.puts("Both rebuilt checkpoints passed strict restore with exact state and metadata.")
  end

  def verify_records!(entries) do
    records = records!()
    true = length(entries) == map_size(records)
    true = Enum.sort(Enum.map(entries, & &1.address)) == Enum.sort(addresses())

    Enum.each(entries, fn entry ->
      record = Map.fetch!(records, Persistence.agent_key(entry.address))
      true = digest(record.value) == entry.record_digest
    end)
  end

  def report(entries) do
    Enum.each(entries, fn entry ->
      changed =
        if Map.has_key?(entry, :target_references),
          do:
            for(
              {module, digest} <- entry.references,
              entry.target_references[module] != digest,
              do: module
            ),
          else: []

      IO.inspect(
        %{
          id: entry.address.id,
          partition: entry.address.partition,
          revision: entry.revision,
          agent_revision: entry.agent_revision,
          state_digest: hex_digest(entry.agent.state),
          changed_references: Enum.sort(changed)
        },
        limit: :infinity
      )
    end)
  end

  def write_new!(path, value) do
    {:ok, file} = File.open(path, [:write, :exclusive, :binary])
    :ok = File.chmod(path, 0o600)
    :ok = IO.binwrite(file, :erlang.term_to_binary(value, [:deterministic]))
    :ok = File.close(file)
  end

  def read!(path) do
    # The operator must provide the protected local file produced by export.
    # Use trusted ETF because it contains validated, application-owned atoms.
    path |> File.read!() |> :erlang.binary_to_term()
  end
end
