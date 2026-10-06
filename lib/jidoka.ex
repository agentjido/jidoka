defmodule Jidoka do
  @moduledoc """
  The public API for the Jidoka Actor server.
  """

  @doc "Creates one disabled data-defined Actor."
  @spec create_actor(map()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def create_actor(attrs), do: Jidoka.Actors.create(attrs)

  @doc "Creates and enables one data-defined Actor."
  @spec create_and_enable_actor(map()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def create_and_enable_actor(attrs), do: Jidoka.Actors.create_and_enable(attrs)

  @doc "Revises one disabled Actor definition."
  @spec revise_actor(String.t(), map()) ::
          {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def revise_actor(identity, attrs), do: Jidoka.Actors.revise(identity, attrs)

  @doc "Enables one Actor and reconciles Runtime."
  @spec enable_actor(String.t()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def enable_actor(identity), do: Jidoka.Actors.enable(identity)

  @doc "Disables one Actor and reconciles Runtime."
  @spec disable_actor(String.t()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def disable_actor(identity), do: Jidoka.Actors.disable(identity)

  @doc "Archives one disabled Actor."
  @spec archive_actor(String.t()) :: :ok | {:error, term()}
  def archive_actor(identity), do: Jidoka.Actors.archive(identity)

  @doc "Lists the Actor definitions in the Jidoka topology."
  @spec list_actors() :: {:ok, [Jidoka.Actors.actor_view()]} | {:error, term()}
  def list_actors, do: Jidoka.Actors.list()

  @doc "Returns one Actor view from the root topology."
  @spec get_actor(String.t()) :: {:ok, Jidoka.Actors.actor_view()} | {:error, term()}
  def get_actor(identity), do: Jidoka.Actors.get(identity)

  @doc "Returns the Actions that product Actor definitions can select."
  @spec actions() :: [map()]
  def actions, do: Jidoka.Library.entries()

  @doc "Returns the root topology runtime status."
  @spec status() :: map() | {:error, term()}
  def status, do: Jidoka.Runtime.status([])

  @doc "Sends one Signal to a topology member."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          term() | {:error, term()}
  def call(identity, signal_type, input, opts \\ []),
    do: Jidoka.Actors.call(identity, signal_type, input, opts)

  @doc "Rebuilds the current Actor projection from the accepted event stream."
  @spec rebuild_actor_projection() ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_actor_projection, do: Jidoka.Actors.rebuild_projection()
end
