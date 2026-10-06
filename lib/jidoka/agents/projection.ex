defmodule Jidoka.Agents.Projection do
  @moduledoc """
  Appends Agent definition events and maintains the current Agent projection.

  The event stream is the durable source for product definition and deployment
  intent. Jido Signals, Turns, and checkpoints stay in Jido runtime storage.
  """

  import Ecto.Changeset, only: [apply_changes: 1, put_change: 3]
  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Jidoka.Agents.{Lowerer, Lowering}
  alias Jidoka.Agents.Legacy.{Agent, AgentEvent}
  alias Jidoka.Repo

  @subject_type "agent"
  @created "agent.created"
  @started "agent.started"
  @event_version 1

  @doc "Appends a definition event and creates its disabled projection atomically."
  @spec save(map() | Lowering.t(), keyword()) :: {:ok, Agent.t()} | {:error, term()}
  def save(attrs, opts \\ [])

  def save(attrs, opts) when is_map(attrs) and not is_struct(attrs) do
    with {:ok, lowering} <- Lowerer.lower(attrs) do
      save(lowering, opts)
    end
  end

  def save(%Lowering{} = lowering, opts) when is_list(opts) do
    changeset = Agent.create_changeset(lowering, Keyword.put(opts, :enabled, false))

    Multi.new()
    |> insert_saved(:save, changeset)
    |> Repo.transaction()
    |> case do
      {:ok, %{save: agent}} -> {:ok, agent}
      {:error, _operation, reason, _changes} -> {:error, reason}
    end
  end

  def save(_attrs, _opts), do: {:error, :invalid_agent_document}

  @doc false
  @spec insert_saved(Multi.t(), term(), Ecto.Changeset.t()) :: Multi.t()
  def insert_saved(multi, operation, %{valid?: false} = changeset) do
    Multi.error(multi, operation, changeset)
  end

  def insert_saved(multi, operation, changeset) do
    agent = apply_changes(changeset)

    event =
      event_changeset(
        agent,
        @created,
        Agent.event_data(agent)
      )

    multi
    |> Multi.insert({operation, :event}, event)
    |> Multi.insert(operation, changeset)
  end

  @doc "Appends a start event and updates the projection atomically."
  @spec start(String.t()) :: {:ok, Agent.t()} | {:error, term()}
  def start(id) when is_binary(id) do
    Repo.transaction(fn ->
      case Repo.one(from agent in Agent, where: agent.id == ^id, lock: "FOR UPDATE") do
        nil ->
          Repo.rollback(:agent_not_found)

        %Agent{enabled: true} = agent ->
          agent

        %Agent{} = agent ->
          changeset = Agent.start_changeset(agent)
          started = apply_changes(changeset)

          with {:ok, _event} <-
                 Repo.insert(event_changeset(started, @started, %{"enabled" => true})),
               {:ok, started} <- Repo.update(changeset) do
            started
          else
            {:error, reason} -> Repo.rollback(reason)
          end
      end
    end)
  end

  def start(_id), do: {:error, :agent_not_found}

  @doc "Rebuilds `jidoka_agents` from the accepted Agent event stream."
  @spec rebuild() ::
          {:ok, %{agents: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild do
    Repo.transaction(fn ->
      lock_projection!()

      events =
        Repo.all(
          from event in AgentEvent,
            where: event.subject_type == @subject_type,
            order_by: [asc: event.subject_id, asc: event.subject_version, asc: event.id]
        )

      with {:ok, agents} <- replay(events),
           {_count, nil} <- Repo.delete_all(Agent),
           :ok <- insert_agents(agents) do
        %{agents: length(agents), events: length(events)}
      else
        {:error, reason} -> Repo.rollback(reason)
        other -> Repo.rollback({:invalid_projection_rebuild, other})
      end
    end)
  end

  defp event_changeset(agent, event_type, data) do
    AgentEvent.changeset(%{
      subject_type: @subject_type,
      subject_id: agent.id,
      subject_version: agent.version,
      event_type: event_type,
      event_version: @event_version,
      data: data,
      metadata: %{}
    })
  end

  defp lock_projection! do
    Ecto.Adapters.SQL.query!(Repo, "LOCK TABLE jidoka_agent_events IN SHARE MODE", [])
    Ecto.Adapters.SQL.query!(Repo, "LOCK TABLE jidoka_agents IN EXCLUSIVE MODE", [])
  end

  defp replay(events) do
    Enum.reduce_while(events, {:ok, %{}}, fn event, {:ok, agents} ->
      current = Map.get(agents, event.subject_id)

      case apply_event(current, event) do
        {:ok, agent} -> {:cont, {:ok, Map.put(agents, event.subject_id, agent)}}
        {:error, reason} -> {:halt, {:error, {:invalid_agent_event, event.id, reason}}}
      end
    end)
    |> case do
      {:ok, agents} -> {:ok, agents |> Map.values() |> Enum.sort_by(& &1.id)}
      {:error, _reason} = error -> error
    end
  end

  defp apply_event(nil, %AgentEvent{
         subject_version: 1,
         event_type: @created,
         event_version: @event_version,
         subject_id: subject_id,
         data: %{
           "definition" => %{"id" => subject_id} = definition,
           "enabled" => false,
           "activation" => activation
         },
         inserted_at: inserted_at
       }) do
    with {:ok, activation} <- activation(activation) do
      changeset =
        definition
        |> Agent.create_changeset(enabled: false, activation: activation, version: 1)
        |> put_change(:inserted_at, inserted_at)
        |> put_change(:updated_at, inserted_at)

      if changeset.valid?,
        do: {:ok, apply_changes(changeset)},
        else: {:error, changeset}
    end
  end

  defp apply_event(nil, %AgentEvent{event_type: @created}),
    do: {:error, :invalid_agent_created_event}

  defp apply_event(%Agent{version: version} = agent, %AgentEvent{
         subject_id: subject_id,
         subject_version: event_version,
         event_type: @started,
         event_version: @event_version,
         data: %{"enabled" => true},
         inserted_at: inserted_at
       })
       when subject_id == agent.id and event_version == version + 1 and agent.enabled == false do
    changeset = agent |> Agent.start_changeset() |> put_change(:updated_at, inserted_at)

    if changeset.valid?,
      do: {:ok, apply_changes(changeset)},
      else: {:error, changeset}
  end

  defp apply_event(%Agent{}, %AgentEvent{event_type: @created}),
    do: {:error, :agent_already_created}

  defp apply_event(%Agent{}, %AgentEvent{event_type: @started}),
    do: {:error, :invalid_agent_started_event}

  defp apply_event(_agent, %AgentEvent{event_type: event_type}),
    do: {:error, {:unsupported_agent_event, event_type}}

  defp activation("eager"), do: {:ok, :eager}
  defp activation("lazy"), do: {:ok, :lazy}
  defp activation(_value), do: {:error, :invalid_agent_activation}

  defp insert_agents(agents) do
    Enum.reduce_while(agents, :ok, fn agent, :ok ->
      case Repo.insert(agent) do
        {:ok, _agent} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end
end
