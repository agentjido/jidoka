defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka Actor server.
  """

  @doc "Creates one disabled data-defined Actor."
  @spec create_actor(map(), keyword()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def create_actor(attrs, opts \\ []), do: Jidoka.Actors.create(attrs, opts)

  @doc "Creates and enables one data-defined Actor."
  @spec create_and_enable_actor(map(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def create_and_enable_actor(attrs, opts \\ []),
    do: Jidoka.Actors.create_and_enable(attrs, opts)

  @doc "Revises one disabled Actor definition."
  @spec revise_actor(String.t(), map(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def revise_actor(identity, attrs, opts \\ []), do: Jidoka.Actors.revise(identity, attrs, opts)

  @doc "Returns accepted canonical definition versions for one Actor."
  @spec actor_definition_history(String.t()) ::
          {:ok, [Jidoka.Actors.definition_history_entry()]} | {:error, term()}
  def actor_definition_history(identity), do: Jidoka.Actors.definition_history(identity)

  @doc "Returns durable Actor events in stream order."
  @spec actor_event_history(String.t()) ::
          {:ok, [Jidoka.Actors.event_history_entry()]} | {:error, term()}
  def actor_event_history(identity), do: Jidoka.Actors.event_history(identity)

  @doc "Restores one historical Actor definition as a new head version."
  @spec restore_actor(String.t(), pos_integer(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def restore_actor(identity, definition_version, opts \\ []),
    do: Jidoka.Actors.restore(identity, definition_version, opts)

  @doc "Changes activation for one disabled Actor with a ready definition."
  @spec set_actor_activation(String.t(), :eager | :lazy, keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def set_actor_activation(identity, activation, opts \\ []),
    do: Jidoka.Actors.set_activation(identity, activation, opts)

  @doc "Enables one Actor and reconciles Runtime."
  @spec enable_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def enable_actor(identity, opts \\ []), do: Jidoka.Actors.enable(identity, opts)

  @doc "Disables one Actor and reconciles Runtime."
  @spec disable_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def disable_actor(identity, opts \\ []), do: Jidoka.Actors.disable(identity, opts)

  @doc "Hibernates one enabled Actor without changing stored intent."
  @spec hibernate_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def hibernate_actor(identity, opts \\ []), do: Jidoka.Actors.hibernate(identity, opts)

  @doc "Thaws one enabled Actor without changing stored intent."
  @spec thaw_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def thaw_actor(identity, opts \\ []), do: Jidoka.Actors.thaw(identity, opts)

  @doc "Archives one disabled Actor."
  @spec archive_actor(String.t(), keyword()) :: :ok | {:error, term()}
  def archive_actor(identity, opts \\ []), do: Jidoka.Actors.archive(identity, opts)

  @doc "Lists the stored Actor definitions and current pool observations."
  @spec list_actors(keyword()) :: {:ok, [Jidoka.Actors.actor_view()]} | {:error, term()}
  def list_actors(opts \\ []), do: Jidoka.Actors.list(opts)

  @doc "Returns one stored Actor and its current pool observation."
  @spec get_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def get_actor(identity, opts \\ []), do: Jidoka.Actors.get(identity, opts)

  @doc "Returns the Actions that product Actor definitions can select."
  @spec actions() :: [map()]
  def actions, do: Jidoka.Library.entries()

  @doc "Runs one Action against supplied in-memory state for workbench testing."
  @spec test_action(String.t(), map(), map()) :: {:ok, map()} | {:error, term()}
  def test_action(id, input, state), do: Jidoka.Library.test_run(id, input, state)

  @doc "Returns read-only Agent pool, storage, and projection health."
  @spec system_health() :: map()
  def system_health, do: Jidoka.System.health()

  @doc "Returns the Jidoka Agent pool status."
  @spec status(keyword()) :: map() | {:error, term()}
  def status(opts \\ []), do: Jidoka.Runtime.status(opts)

  @doc "Sends one Signal to an enabled Actor in the Agent pool."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          term() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []),
    do: Jidoka.Actors.call(identity, signal_type, input, opts)

  @doc "Creates one durable AI Session for an Actor."
  @spec create_session(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  def create_session(actor_id, attrs \\ %{}), do: Jidoka.Sessions.create(actor_id, attrs)

  @doc "Lists one Actor's durable AI Sessions."
  @spec list_sessions(String.t()) :: {:ok, [map()]} | {:error, term()}
  def list_sessions(actor_id), do: Jidoka.Sessions.list(actor_id)

  @doc "Returns one durable AI Session and its ordered Messages."
  @spec get_session(String.t()) :: {:ok, map()} | {:error, term()}
  def get_session(session_id), do: Jidoka.Sessions.get(session_id)

  @doc "Sends one Message through a selected durable AI Session."
  @spec send_message(String.t(), String.t(), keyword()) :: term() | {:error, term()}
  def send_message(session_id, input, opts \\ []),
    do: Jidoka.Sessions.send_message(session_id, input, opts)

  @doc "Rebuilds the current Actor projection from the accepted event stream."
  @spec rebuild_actor_projection() ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_actor_projection, do: Jidoka.Actors.rebuild_projection()
end
