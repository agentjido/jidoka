defmodule Jidoka.Actors.Store do
  @moduledoc """
  Closed persistence boundary for Actor definitions.

  Ash Resources, Ash errors, Repos, and adapter details must not leave this
  module or its backend modules.
  """

  require Ash.Query

  alias Jidoka.Actors.{Actor, ActorEvent, DerivedActor, Domain, Replay}
  alias Jidoka.Actors.StoredActor

  @storage Application.compile_env!(:jidoka, :storage)
  @backend if(@storage.target == :server,
             do: Jidoka.Actors.Store.Postgres,
             else: Jidoka.Actors.Store.Sqlite
           )
  @resources [ActorEvent, Actor]
  @subject_type ActorEvent.subject_type()
  @created ActorEvent.created_type()
  @revised ActorEvent.revised_type()
  @enabled ActorEvent.enabled_type()
  @disabled ActorEvent.disabled_type()
  @archived ActorEvent.archived_type()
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

  @doc "Appends an Actor created event and creates its disabled projection."
  @spec create(DerivedActor.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def create(actor, opts \\ [])

  def create(%DerivedActor{} = actor, opts) when is_list(opts) do
    with :ok <- valid_new_derived_actor(actor) do
      transact(fn ->
        with :ok <- @backend.lock_writer([actor.id]),
             {:ok, stored} <- create_in_transaction(actor, opts) do
          stored
        end
      end)
      |> stored_result()
    end
  end

  def create(_actor, _opts), do: {:error, {:invalid_derived_actor, :expected_derived_actor}}

  @doc "Appends an Actor revised event and replaces one disabled Actor definition."
  @spec revise(DerivedActor.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def revise(actor, opts \\ [])

  def revise(%DerivedActor{} = actor, opts) when is_list(opts) do
    with :ok <- valid_new_derived_actor(actor) do
      transact(fn ->
        with :ok <- @backend.lock_writer([actor.id]),
             {:ok, current} <- read_for_update(actor.id),
             :ok <- expected_version(current, opts),
             {:ok, revised} <- revise_in_transaction(current, actor, opts) do
          revised
        end
      end)
      |> stored_result()
    end
  end

  def revise(_actor, _opts), do: {:error, {:invalid_derived_actor, :expected_derived_actor}}

  @doc "Appends an Actor enabled event once and enables the Actor projection."
  @spec enable(String.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def enable(id, opts \\ [])

  def enable(id, opts) when is_binary(id) and is_list(opts) do
    result =
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             {:ok, actor} <- read_for_update(id),
             :ok <- expected_version(actor, opts) do
          if actor.enabled do
            actor
          else
            enable_in_transaction(actor, opts)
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

  def enable(_id, _opts), do: {:error, :actor_not_found}

  @doc "Appends an Actor disabled event once and disables the Actor projection."
  @spec disable(String.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def disable(id, opts \\ [])

  def disable(id, opts) when is_binary(id) and is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, actor} <- read_for_update(id),
           :ok <- expected_version(actor, opts) do
        if actor.enabled do
          disable_in_transaction(actor, opts)
        else
          actor
        end
      end
    end)
    |> stored_result()
  end

  def disable(_id, _opts), do: {:error, :actor_not_found}

  @doc "Appends an Actor archived event and removes its disabled projection."
  @spec archive(String.t(), keyword()) :: :ok | {:error, term()}
  def archive(id, opts \\ [])

  def archive(id, opts) when is_binary(id) and is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]) do
        case read_for_update_optional(id) do
          {:ok, nil} ->
            already_archived(id, opts)

          {:ok, actor} ->
            with :ok <- expected_version(actor, opts),
                 do: archive_in_transaction(actor, opts)

          {:error, _reason} = error ->
            error
        end
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, _reason} = error -> error
    end
  end

  def archive(_id, _opts), do: {:error, :actor_not_found}

  @doc "Creates and enables every missing Actor in one transaction."
  @spec import_missing([DerivedActor.t()], keyword()) :: :ok | {:error, term()}
  def import_missing(actors, opts \\ [])

  def import_missing(actors, opts) when is_list(actors) and is_list(opts) do
    with :ok <- validate_new_derived_actors(actors) do
      ids = actors |> Enum.map(& &1.id) |> Enum.sort()

      transact(fn ->
        with :ok <- @backend.lock_writer(ids),
             {:ok, existing_ids} <- existing_ids(ids),
             :ok <- import_actors(actors, existing_ids, opts) do
          :ok
        end
      end)
      |> case do
        {:ok, :ok} -> :ok
        {:error, _reason} = error -> error
      end
    end
  end

  def import_missing(_actors, _opts),
    do: {:error, {:invalid_derived_actor, :expected_derived_actor_list}}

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

  defp create_in_transaction(actor, opts) do
    attrs = actor_attributes(actor)

    with {:ok, _event} <- create_event(created_event(actor)),
         :ok <- run_step(opts, :after_event),
         {:ok, stored} <- create_actor(attrs),
         :ok <- run_step(opts, :after_projection) do
      {:ok, stored}
    end
  end

  defp revise_in_transaction(current, revised, opts) do
    current_document = current |> StoredActor.from_record() |> StoredActor.document()

    cond do
      current.enabled ->
        halt(:actor_must_be_disabled)

      current_document == revised.document and current.activation == revised.activation ->
        {:ok, current}

      true ->
        revised_version = current.version + 1

        attrs =
          StoredActor.revised_attributes(revised.document, revised.activation, revised_version)

        with {:ok, _event} <-
               create_event(%{
                 subject_type: @subject_type,
                 subject_id: current.id,
                 subject_version: revised_version,
                 event_type: @revised,
                 event_version: @event_version,
                 data: %{
                   "definition" => revised.document,
                   "activation" => Atom.to_string(revised.activation)
                 },
                 metadata: %{}
               }),
             :ok <- run_step(opts, :after_event),
             {:ok, actor} <- update_actor(current, Map.drop(attrs, [:id])),
             :ok <- run_step(opts, :after_projection) do
          {:ok, actor}
        end
    end
  end

  defp enable_in_transaction(actor, opts) do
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

  defp disable_in_transaction(actor, opts) do
    disabled_version = actor.version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: disabled_version,
             event_type: @disabled,
             event_version: @event_version,
             data: %{"enabled" => false},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, disabled} <- update_actor(actor, %{enabled: false, version: disabled_version}),
         :ok <- run_step(opts, :after_projection) do
      disabled
    end
  end

  defp archive_in_transaction(%Actor{enabled: true}, _opts), do: halt(:actor_must_be_disabled)

  defp archive_in_transaction(actor, opts) do
    archived_version = actor.version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: archived_version,
             event_type: @archived,
             event_version: @event_version,
             data: %{"archived" => true},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         :ok <- Ash.destroy(actor, domain: Domain, authorize?: false),
         :ok <- run_step(opts, :after_projection) do
      :ok
    end
  end

  defp created_event(actor) do
    %{
      subject_type: @subject_type,
      subject_id: actor.id,
      subject_version: 1,
      event_type: @created,
      event_version: @event_version,
      data: %{
        "definition" => actor.document,
        "enabled" => false,
        "activation" => Atom.to_string(actor.activation)
      },
      metadata: %{}
    }
  end

  defp actor_attributes(actor) do
    StoredActor.attributes_from_document(actor.document, actor.activation)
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
    case read_for_update_optional(id) do
      {:ok, nil} -> halt(:actor_not_found)
      {:ok, actor} -> {:ok, actor}
      {:error, _error} = error -> error
    end
  end

  defp read_for_update_optional(id) do
    Ash.get(
      Actor,
      id,
      [domain: Domain, authorize?: false, not_found_error?: false] ++
        @backend.read_lock_options()
    )
  end

  defp already_archived(id, opts) do
    ActorEvent
    |> Ash.Query.filter(subject_type: @subject_type, subject_id: id, event_type: @archived)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, [%ActorEvent{} = event | _events]} -> expected_archived_version(event, opts)
      {:ok, []} -> halt(:actor_not_found)
      {:error, _error} = error -> error
    end
  end

  defp expected_archived_version(event, opts) do
    case Keyword.fetch(opts, :expected_version) do
      :error ->
        :ok

      {:ok, expected} when expected + 1 == event.subject_version ->
        :ok

      {:ok, expected} ->
        halt({:actor_version_conflict, event.subject_id, expected, event.subject_version})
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

  defp import_actors(actors, existing_ids, opts) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      if MapSet.member?(existing_ids, actor.id) do
        {:cont, :ok}
      else
        case create_and_enable_in_transaction(actor, opts) do
          {:ok, _actor} -> {:cont, :ok}
          {:error, reason} -> {:halt, halt({:actor_import_failed, actor.id, reason})}
        end
      end
    end)
  end

  defp create_and_enable_in_transaction(derived, opts) do
    with {:ok, actor} <- create_in_transaction(derived, opts) do
      case enable_in_transaction(actor, opts) do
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

  defp expected_version(actor, opts) do
    case Keyword.fetch(opts, :expected_version) do
      :error ->
        :ok

      {:ok, expected} when expected == actor.version ->
        :ok

      {:ok, expected} ->
        halt({:actor_version_conflict, actor.id, expected, actor.version})
    end
  end

  defp stored_result({:ok, %Actor{} = resource}),
    do: {:ok, StoredActor.from_record(resource)}

  defp stored_result({:error, _reason} = error), do: error

  defp normalize_error(error) do
    if Ash.Error.ash_error?(error), do: @storage_error, else: error
  end

  defp validate_new_derived_actors(actors) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      case valid_new_derived_actor(actor) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp valid_new_derived_actor(actor) do
    with :ok <- DerivedActor.validate(actor) do
      if actor.enabled,
        do: {:error, {:invalid_derived_actor, :store_requires_disabled_actor}},
        else: :ok
    end
  end

  defp actor_attribute_keys do
    [:id, :name, :description, :definition, :initial_state, :enabled, :activation, :version]
  end

  defp valid_id?(id), do: byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
end
