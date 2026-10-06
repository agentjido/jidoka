defmodule Jidoka.Actors.Store do
  @moduledoc """
  Closed persistence boundary for Actor definitions.

  Ash Resources, Ash errors, Repos, and adapter details must not leave this
  module or its backend modules.
  """

  require Ash.Query

  alias Jidoka.Actors.{Actor, ActorEvent, Domain, Lowerer, Lowering, Replay}
  alias Jidoka.Actors.StoredActor

  @storage Application.compile_env!(:jidoka, :storage)
  @backend if(@storage.target == :server,
             do: Jidoka.Actors.Store.Postgres,
             else: Jidoka.Actors.Store.Sqlite
           )
  @resources [ActorEvent, Actor]
  @subject_type ActorEvent.subject_type()
  @created ActorEvent.created_type()
  @enabled ActorEvent.enabled_type()
  @event_version ActorEvent.event_version()
  @storage_error :actor_storage_error
  @transaction_error_key {__MODULE__, :transaction_error}

  @doc "Returns one stored Actor."
  @spec get(String.t()) ::
          {:ok, StoredActor.t()} | {:error, :actor_not_found | :actor_storage_error}
  def get(id) when is_binary(id) do
    if valid_id?(id) do
      case Ash.get(Actor, id, domain: Domain, authorize?: false, not_found_error?: false) do
        {:ok, nil} -> {:error, :actor_not_found}
        {:ok, resource} -> {:ok, StoredActor.from_record(resource)}
        {:error, _error} -> {:error, @storage_error}
      end
    else
      {:error, :actor_not_found}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def get(_id), do: {:error, :actor_not_found}

  @doc "Lists all stored Actors in identity order."
  @spec list() :: {:ok, [StoredActor.t()]} | {:error, :actor_storage_error}
  def list do
    Actor
    |> Ash.Query.sort(:id)
    |> read_actors()
  end

  @doc "Lists enabled stored Actors in identity order."
  @spec enabled() :: {:ok, [StoredActor.t()]} | {:error, :actor_storage_error}
  def enabled do
    Actor
    |> Ash.Query.filter(enabled: true)
    |> Ash.Query.sort(:id)
    |> read_actors()
  end

  defp read_actors(query) do
    query
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, resources} -> {:ok, Enum.map(resources, &StoredActor.from_record/1)}
      {:error, _error} -> {:error, @storage_error}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  @doc "Appends an Actor definition event and creates its disabled projection."
  @spec save(map() | Lowering.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def save(attrs, opts \\ [])

  def save(attrs, opts) when is_map(attrs) and not is_struct(attrs) and is_list(opts) do
    with {:ok, lowering} <- Lowerer.lower(attrs), do: save(lowering, opts)
  end

  def save(%Lowering{} = lowering, opts) when is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([lowering.id]),
           {:ok, actor} <- save_in_transaction(lowering, opts) do
        actor
      end
    end)
    |> stored_result()
  end

  def save(_attrs, _opts), do: {:error, :invalid_actor_document}

  @doc "Appends a start event once and enables the Actor projection."
  @spec start(String.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def start(id, opts \\ [])

  def start(id, opts) when is_binary(id) and is_list(opts) do
    result =
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             {:ok, actor} <- read_for_update(id) do
          if actor.enabled do
            actor
          else
            start_in_transaction(actor, opts)
          end
        end
      end)
      |> stored_result()

    case result do
      {:error, :actor_storage_error} = error ->
        case get(id) do
          {:ok, %StoredActor{enabled: true} = actor} -> {:ok, actor}
          _other -> error
        end

      other ->
        other
    end
  end

  def start(_id, _opts), do: {:error, :actor_not_found}

  @doc "Creates and enables every missing Actor in one transaction."
  @spec import_missing([Lowering.t()], keyword()) :: :ok | {:error, term()}
  def import_missing(lowerings, opts \\ []) when is_list(lowerings) and is_list(opts) do
    ids = lowerings |> Enum.map(& &1.id) |> Enum.sort()

    transact(fn ->
      with :ok <- @backend.lock_writer(ids),
           {:ok, existing_ids} <- existing_ids(ids),
           :ok <- import_lowerings(lowerings, existing_ids, opts) do
        :ok
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _reason} = error -> error
    end
  end

  @doc "Rebuilds the Actor projection from the complete accepted event stream."
  @spec rebuild(keyword()) ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild(opts \\ []) when is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_rebuild(),
           {:ok, events} <- read_events(),
           {:ok, actors} <- replay(events),
           :ok <- replace_projection(actors, opts) do
        %{actors: length(actors), events: length(events)}
      end
    end)
  end

  @doc false
  @spec transaction_contract() :: :ok | {:error, :actor_storage_error}
  def transaction_contract do
    if @backend.transaction_contract?(Actor, ActorEvent, @storage.repo),
      do: :ok,
      else: {:error, @storage_error}
  end

  @doc false
  @spec audit_snapshot() :: {:ok, map()} | {:error, term()}
  def audit_snapshot do
    with {:ok, actors} <- list(),
         {:ok, events} <- read_events(),
         {:ok, replayed} <- Replay.replay(events) do
      {:ok,
       %{
         actors: actors,
         events: Enum.map(events, &event_value/1),
         replayed: replayed,
         schema: %{
           actors: resource_attributes(Actor),
           events: resource_attributes(ActorEvent)
         }
       }}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  defp save_in_transaction(lowering, opts) do
    activation = Keyword.get(opts, :activation, :lazy)
    attrs = actor_attributes(lowering, activation)

    with {:ok, _event} <- create_event(created_event(lowering, activation)),
         :ok <- run_step(opts, :after_event),
         {:ok, actor} <- create_actor(attrs),
         :ok <- run_step(opts, :after_projection) do
      {:ok, actor}
    end
  end

  defp start_in_transaction(actor, opts) do
    enabled_version = actor.version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: enabled_version,
             event_type: @enabled,
             event_version: @event_version,
             data: %{"enabled" => true},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, enabled} <- update_actor(actor, %{enabled: true, version: enabled_version}),
         :ok <- run_step(opts, :after_projection) do
      enabled
    end
  end

  defp created_event(lowering, activation) do
    %{
      subject_type: @subject_type,
      subject_id: lowering.id,
      subject_version: 1,
      event_type: @created,
      event_version: @event_version,
      data: %{
        "definition" => lowering.document,
        "enabled" => false,
        "activation" => Atom.to_string(activation)
      },
      metadata: %{}
    }
  end

  defp actor_attributes(lowering, activation) do
    StoredActor.attributes_from_document(lowering.document, activation)
  end

  defp create_event(attrs) do
    ActorEvent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_actor(attrs) do
    Actor
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create(domain: Domain, authorize?: false)
  end

  defp create_replayed_actor(%StoredActor{} = actor) do
    changeset =
      Actor
      |> Ash.Changeset.for_create(
        :create,
        Map.take(Map.from_struct(actor), actor_attribute_keys())
      )
      |> Ash.Changeset.force_change_attribute(:inserted_at, actor.inserted_at)
      |> Ash.Changeset.force_change_attribute(:updated_at, actor.updated_at)

    Ash.create(changeset, domain: Domain, authorize?: false)
  end

  defp update_actor(actor, attrs) do
    actor
    |> Ash.Changeset.for_update(:update, attrs)
    |> Ash.update(domain: Domain, authorize?: false)
  end

  defp read_for_update(id) do
    case Ash.get(
           Actor,
           id,
           [domain: Domain, authorize?: false, not_found_error?: false] ++
             @backend.read_lock_options()
         ) do
      {:ok, nil} -> halt(:actor_not_found)
      {:ok, actor} -> {:ok, actor}
      {:error, _error} = error -> error
    end
  end

  defp existing_ids([]), do: {:ok, MapSet.new()}

  defp existing_ids(ids) do
    Actor
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, actors} -> {:ok, MapSet.new(actors, & &1.id)}
      {:error, _error} = error -> error
    end
  end

  defp import_lowerings(lowerings, existing_ids, opts) do
    Enum.reduce_while(lowerings, :ok, fn lowering, :ok ->
      if MapSet.member?(existing_ids, lowering.id) do
        {:cont, :ok}
      else
        case save_and_start_in_transaction(lowering, opts) do
          {:ok, _actor} -> {:cont, :ok}
          {:error, reason} -> {:halt, halt({:actor_import_failed, lowering.id, reason})}
        end
      end
    end)
  end

  defp save_and_start_in_transaction(lowering, opts) do
    with {:ok, actor} <- save_in_transaction(lowering, opts) do
      case start_in_transaction(actor, opts) do
        %Actor{} = enabled -> {:ok, enabled}
        {:error, _reason} = error -> error
      end
    end
  end

  defp read_events do
    ActorEvent
    |> Ash.Query.filter(subject_type: @subject_type)
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp replay(events) do
    case Replay.replay(events) do
      {:ok, actors} -> {:ok, actors}
      {:error, reason} -> halt(reason)
    end
  end

  defp event_value(event) do
    Map.take(event, [
      :id,
      :subject_type,
      :subject_id,
      :subject_version,
      :event_type,
      :event_version,
      :data,
      :metadata,
      :inserted_at
    ])
  end

  defp resource_attributes(resource) do
    resource
    |> Ash.Resource.Info.attributes()
    |> Enum.map(&{&1.name, &1.type, &1.allow_nil?})
    |> Enum.sort()
  end

  defp replace_projection(actors, opts) do
    with {:ok, current} <- Ash.read(Actor, domain: Domain, authorize?: false),
         :ok <- destroy_actors(current),
         :ok <- run_step(opts, :after_projection_delete),
         :ok <- insert_actors(actors),
         :ok <- run_step(opts, :after_projection) do
      :ok
    end
  end

  defp destroy_actors(actors) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      case Ash.destroy(actor, domain: Domain, authorize?: false) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp insert_actors(actors) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      case create_replayed_actor(actor) do
        {:ok, _resource} -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp transact(fun) do
    Process.delete(@transaction_error_key)

    result = Ash.transact(@resources, fun, timeout: 15_000)
    original_error = Process.delete(@transaction_error_key)

    case result do
      {:ok, value} -> {:ok, value}
      {:error, _error} when not is_nil(original_error) -> {:error, original_error}
      {:error, error} -> {:error, normalize_error(error)}
    end
  after
    Process.delete(@transaction_error_key)
  end

  defp halt(reason) do
    Process.put(@transaction_error_key, reason)
    {:error, reason}
  end

  defp run_step(opts, step) do
    case Keyword.get(opts, :on_step) do
      nil ->
        :ok

      callback when is_function(callback, 1) ->
        case callback.(step) do
          :ok -> :ok
          {:error, reason} -> halt(reason)
          other -> halt({:invalid_store_step_result, step, other})
        end
    end
  end

  defp stored_result({:ok, %Actor{} = resource}),
    do: {:ok, StoredActor.from_record(resource)}

  defp stored_result({:error, _reason} = error), do: error

  defp normalize_error(error) do
    if Ash.Error.ash_error?(error), do: @storage_error, else: error
  end

  defp actor_attribute_keys do
    [:id, :name, :description, :definition, :initial_state, :enabled, :activation, :version]
  end

  defp valid_id?(id), do: byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
end
