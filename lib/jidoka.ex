defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka Actor server.
  """

  @doc "Creates one disabled data-defined Actor."
  @spec create_actor(map(), keyword()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate create_actor(attrs, opts \\ []), to: Jidoka.Actors, as: :create

  @doc "Creates and enables one data-defined Actor."
  @spec create_and_enable_actor(map(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate create_and_enable_actor(attrs, opts \\ []),
    to: Jidoka.Actors,
    as: :create_and_enable

  @doc "Revises one disabled Actor definition."
  @spec revise_actor(String.t(), map(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate revise_actor(identity, attrs, opts \\ []), to: Jidoka.Actors, as: :revise

  @doc "Returns accepted canonical definition versions for one Actor."
  @spec actor_definition_history(String.t()) ::
          {:ok, [Jidoka.Actors.definition_history_entry()]} | {:error, term()}
  defdelegate actor_definition_history(identity), to: Jidoka.Actors, as: :definition_history

  @doc "Returns durable Actor events in stream order."
  @spec actor_event_history(String.t()) ::
          {:ok, [Jidoka.Actors.event_history_entry()]} | {:error, term()}
  defdelegate actor_event_history(identity), to: Jidoka.Actors, as: :event_history

  @doc "Restores one historical Actor definition as a new head version."
  @spec restore_actor(String.t(), pos_integer(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate restore_actor(identity, definition_version, opts \\ []),
    to: Jidoka.Actors,
    as: :restore

  @doc "Changes activation for one disabled Actor with a ready definition."
  @spec set_actor_activation(String.t(), :eager | :lazy, keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate set_actor_activation(identity, activation, opts \\ []),
    to: Jidoka.Actors,
    as: :set_activation

  @doc "Enables one Actor and reconciles Runtime."
  @spec enable_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate enable_actor(identity, opts \\ []), to: Jidoka.Actors, as: :enable

  @doc "Disables one Actor and reconciles Runtime."
  @spec disable_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate disable_actor(identity, opts \\ []), to: Jidoka.Actors, as: :disable

  @doc "Hibernates one enabled Actor without changing stored intent."
  @spec hibernate_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate hibernate_actor(identity, opts \\ []), to: Jidoka.Actors, as: :hibernate

  @doc "Thaws one enabled Actor without changing stored intent."
  @spec thaw_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate thaw_actor(identity, opts \\ []), to: Jidoka.Actors, as: :thaw

  @doc "Archives one disabled Actor."
  @spec archive_actor(String.t(), keyword()) :: :ok | {:error, term()}
  defdelegate archive_actor(identity, opts \\ []), to: Jidoka.Actors, as: :archive

  @doc "Lists the stored Actor definitions and current pool observations."
  @spec list_actors(keyword()) :: {:ok, [Jidoka.Actors.actor_view()]} | {:error, term()}
  defdelegate list_actors(opts \\ []), to: Jidoka.Actors, as: :list

  @doc "Returns one stored Actor and its current pool observation."
  @spec get_actor(String.t(), keyword()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  defdelegate get_actor(identity, opts \\ []), to: Jidoka.Actors, as: :get

  @doc "Lists the Agent definitions in the capability Catalog."
  @spec agent_catalog() :: [map()]
  defdelegate agent_catalog(), to: Jidoka.Capabilities, as: :agents

  @doc "Builds one Actor document from an Agent in the capability Catalog."
  @spec instantiate_agent(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate instantiate_agent(agent_id, attrs), to: Jidoka.Capabilities

  @doc "Returns the Actions that product Actor definitions can select."
  @spec actions() :: [map()]
  defdelegate actions(), to: Jidoka.Capabilities, as: :entries

  @doc "Runs one Action against supplied in-memory state for workbench testing."
  @spec test_action(String.t(), map(), map()) :: {:ok, map()} | {:error, term()}
  defdelegate test_action(id, input, state), to: Jidoka.Capabilities, as: :test_run

  @doc "Returns read-only Agent pool, storage, and projection health."
  @spec system_health() :: map()
  defdelegate system_health(), to: Jidoka.System, as: :health

  @doc "Returns the Jidoka Agent pool status."
  @spec status(keyword()) :: map() | {:error, term()}
  defdelegate status(opts \\ []), to: Jidoka.Runtime

  @doc "Sends one Signal to an enabled Actor in the Agent pool."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          term() | {:error, term()}
  defdelegate call(identity, signal_type, input, opts \\ []), to: Jidoka.Actors

  @doc "Creates one durable AI Session for an Actor."
  @spec create_session(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate create_session(actor_id, attrs \\ %{}), to: Jidoka.Sessions, as: :create

  @doc "Lists one Actor's durable AI Sessions."
  @spec list_sessions(String.t()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_sessions(actor_id), to: Jidoka.Sessions, as: :list

  @doc "Returns one durable AI Session and its ordered Messages."
  @spec get_session(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_session(session_id), to: Jidoka.Sessions, as: :get

  @doc "Closes one durable AI Session."
  @spec close_session(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate close_session(session_id), to: Jidoka.Sessions, as: :close

  @doc "Sends one Message through a selected durable AI Session."
  @spec send_message(String.t(), String.t(), keyword()) :: term() | {:error, term()}
  defdelegate send_message(session_id, input, opts \\ []), to: Jidoka.Sessions

  @doc "Rebuilds the current Actor projection from the accepted event stream."
  @spec rebuild_actor_projection() ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  defdelegate rebuild_actor_projection(), to: Jidoka.Actors, as: :rebuild_projection
end
