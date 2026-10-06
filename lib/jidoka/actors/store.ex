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
  @activation_changed ActorEvent.activation_changed_type()
  @definition_prepared ActorEvent.definition_prepared_type()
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

  @doc "Returns the accepted definition history for one Actor."
  @spec definition_history(String.t()) :: {:ok, [map()]} | {:error, term()}
  def definition_history(id) when is_binary(id) do
    if valid_id?(id) do
      case read_definition_events(id) do
        {:ok, []} ->
          {:error, :actor_not_found}

        {:ok, events} ->
          definition_history_values(events)

        {:error, _error} ->
          {:error, @storage_error}
      end
    else
      {:error, :actor_not_found}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def definition_history(_id), do: {:error, :actor_not_found}

  @doc "Returns the complete durable event history for one Actor."
  @spec event_history(String.t()) :: {:ok, [map()]} | {:error, term()}
  def event_history(id) when is_binary(id) do
    if valid_id?(id) do
      case read_actor_events(id) do
        {:ok, []} ->
          {:error, :actor_not_found}

        {:ok, events} ->
          {:ok, Enum.map(events, &public_event_value/1)}

        {:error, _error} ->
          {:error, @storage_error}
      end
    else
      {:error, :actor_not_found}
    end
  rescue
    _exception -> {:error, @storage_error}
  end

  def event_history(_id), do: {:error, :actor_not_found}

  @doc false
  @spec with_definition_command(String.t(), keyword(), (-> result)) :: result when result: term()
  def with_definition_command(id, opts, operation)
      when is_binary(id) and is_list(opts) and is_function(operation, 0) do
    if valid_id?(id) do
      :global.trans({{__MODULE__, :definition_command, id}, self()}, operation)
    else
      {:error, :actor_not_found}
    end
  rescue
    _exception -> {:error, @storage_error}
  catch
    _kind, _reason -> {:error, @storage_error}
  end

  def with_definition_command(_id, _opts, _operation), do: {:error, @storage_error}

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
             :ok <- expected_stream_version(current, opts),
             {:ok, revised} <- revise_in_transaction(current, actor, opts) do
          revised
        end
      end)
      |> stored_result()
    end
  end

  def revise(_actor, _opts), do: {:error, {:invalid_derived_actor, :expected_derived_actor}}

  @doc "Restores one accepted definition as a new append-only head."
  @spec restore(String.t(), pos_integer(), DerivedActor.t(), keyword()) ::
          {:ok, StoredActor.t()} | {:error, term()}
  def restore(id, definition_version, actor, opts \\ [])

  def restore(id, definition_version, %DerivedActor{} = actor, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    with :ok <- valid_new_derived_actor(actor),
         :ok <- matching_actor_id(id, actor.id) do
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             {:ok, current} <- read_for_update(id),
             :ok <- expected_stream_version(current, opts),
             {:ok, restored} <-
               restore_in_transaction(current, definition_version, actor, opts) do
          restored
        end
      end)
      |> stored_result()
    end
  end

  def restore(_id, _definition_version, _actor, _opts),
    do: {:error, :invalid_actor_definition_version}

  @doc false
  @spec restore_source(String.t(), pos_integer(), keyword()) ::
          {:ok, {StoredActor.t(), map()}} | {:error, term()}
  def restore_source(id, definition_version, opts \\ [])

  def restore_source(id, definition_version, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, current} <- read_for_update(id),
           :ok <- expected_stream_version(current, opts),
           {:ok, source} <- read_definition_event(id, definition_version) do
        {current, source.data["definition"]}
      end
    end)
    |> case do
      {:ok, {%Actor{} = current, document}} when is_map(document) ->
        {:ok, {StoredActor.from_record(current), document}}

      {:error, _reason} = error ->
        error

      _other ->
        {:error, @storage_error}
    end
  end

  def restore_source(_id, _definition_version, _opts),
    do: {:error, :invalid_actor_definition_version}

  @doc "Appends an Actor enabled event once and enables the Actor projection."
  @spec enable(String.t(), keyword()) :: {:ok, StoredActor.t()} | {:error, term()}
  def enable(id, opts \\ [])

  def enable(id, opts) when is_binary(id) and is_list(opts) do
    result =
      transact(fn ->
        with :ok <- @backend.lock_writer([id]),
             {:ok, actor} <- read_for_update(id),
             :ok <- expected_stream_version(actor, opts),
             :ok <- definition_ready(actor) do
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
           :ok <- expected_stream_version(actor, opts) do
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

  @doc false
  @spec set_activation(String.t(), :eager | :lazy, keyword()) ::
          {:ok, StoredActor.t()} | {:error, term()}
  def set_activation(id, activation, opts \\ [])

  def set_activation(id, activation, opts)
      when is_binary(id) and activation in [:eager, :lazy] and is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, actor} <- read_for_update(id),
           :ok <- expected_stream_version(actor, opts),
           :ok <- definition_ready(actor),
           :ok <- actor_disabled(actor) do
        if actor.activation == activation do
          actor
        else
          activation_changed_in_transaction(actor, activation, opts)
        end
      end
    end)
    |> stored_result()
  end

  def set_activation(_id, _activation, _opts), do: {:error, :invalid_actor_activation}

  @doc false
  @spec definition_prepared(String.t(), pos_integer(), keyword()) ::
          {:ok, StoredActor.t()} | {:error, term()}
  def definition_prepared(id, definition_version, opts \\ [])

  def definition_prepared(id, definition_version, opts)
      when is_binary(id) and is_integer(definition_version) and definition_version > 0 and
             is_list(opts) do
    transact(fn ->
      with :ok <- @backend.lock_writer([id]),
           {:ok, actor} <- read_for_update(id),
           :ok <- expected_stream_version(actor, opts),
           :ok <- pending_definition(actor, definition_version) do
        definition_prepared_in_transaction(actor, opts)
      end
    end)
    |> stored_result()
  end

  def definition_prepared(_id, _definition_version, _opts),
    do: {:error, :invalid_actor_definition_version}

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
            with :ok <- expected_stream_version(actor, opts),
                 :ok <- definition_ready(actor),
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
             {:ok, existing_actors} <- existing_actors(ids),
             {:ok, existing_streams} <- existing_streams(ids),
             :ok <- import_actors(actors, existing_actors, existing_streams, opts) do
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
    transact(fn ->
      with :ok <- @backend.lock_rebuild(),
           {:ok, actors} <- read_audit_actors(),
           {:ok, events} <- read_audit_events(),
           {:ok, replayed} <- replay(events),
           :ok <- matching_projection(actors, replayed) do
        %{
          actors: actors,
          events: Enum.map(events, &event_value/1),
          replayed: replayed,
          schema: %{
            actors: resource_attributes(Actor),
            events: resource_attributes(ActorEvent)
          }
        }
      end
    end)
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

    with {:ok, state_policy, definition_status} <- definition_transition(opts) do
      cond do
        current.definition_status == :reset_pending ->
          pending_revision_retry(current, revised, state_policy, opts)

        current.enabled ->
          halt(:actor_must_be_disabled)

        current_document == revised.document ->
          {:ok, current}

        true ->
          append_revision(current, revised, state_policy, definition_status, opts)
      end
    end
  end

  defp restore_in_transaction(current, definition_version, restored, opts) do
    with {:ok, state_policy, definition_status} <- definition_transition(opts) do
      cond do
        current.definition_status == :reset_pending ->
          pending_revision_retry(current, restored, state_policy, opts)

        current.enabled ->
          halt(:actor_must_be_disabled)

        true ->
          with {:ok, source} <- read_definition_event(current.id, definition_version),
               :ok <- matching_restored_document(source, restored.document) do
            if definition_version == current.definition_version do
              {:ok, current}
            else
              append_revision(
                current,
                restored,
                state_policy,
                definition_status,
                Keyword.put(opts, :restored_from_definition_version, definition_version)
              )
            end
          end
      end
    end
  end

  defp append_revision(current, revised, state_policy, definition_status, opts) do
    stream_version = current.stream_version + 1
    definition_version = current.definition_version + 1

    attrs =
      StoredActor.revised_attributes(
        revised.document,
        current.activation,
        stream_version,
        definition_version,
        definition_status
      )

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: current.id,
             subject_version: stream_version,
             event_type: @revised,
             event_version: @event_version,
             data:
               revised_event_data(
                 revised.document,
                 definition_version,
                 definition_status,
                 state_policy,
                 opts
               ),
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, actor} <- update_actor(current, Map.drop(attrs, [:id])),
         :ok <- run_step(opts, :after_projection) do
      {:ok, actor}
    end
  end

  defp pending_revision_retry(current, revised, state_policy, opts) do
    current_document = current |> StoredActor.from_record() |> StoredActor.document()

    with {:ok, _expected_stream_version} <- Keyword.fetch(opts, :expected_stream_version),
         {:ok, event} <- read_definition_event(current.id, current.definition_version),
         true <-
           state_policy == :reset and current_document == revised.document and
             event.data["state_policy"] == "reset" and
             event.data["restored_from_definition_version"] ==
               Keyword.get(opts, :restored_from_definition_version) do
      {:ok, current}
    else
      :error -> halt(:actor_definition_reset_conflict)
      false -> halt(:actor_definition_reset_conflict)
      {:error, _reason} = error -> error
    end
  end

  defp enable_in_transaction(actor, opts) do
    stream_version = actor.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: stream_version,
             event_type: @enabled,
             event_version: @event_version,
             data: %{"enabled" => true},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, enabled} <-
           update_actor(actor, %{enabled: true, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      enabled
    end
  end

  defp disable_in_transaction(actor, opts) do
    stream_version = actor.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: stream_version,
             event_type: @disabled,
             event_version: @event_version,
             data: %{"enabled" => false},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, disabled} <-
           update_actor(actor, %{enabled: false, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      disabled
    end
  end

  defp activation_changed_in_transaction(actor, activation, opts) do
    stream_version = actor.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: stream_version,
             event_type: @activation_changed,
             event_version: @event_version,
             data: %{"activation" => Atom.to_string(activation)},
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, changed} <-
           update_actor(actor, %{activation: activation, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      changed
    end
  end

  defp definition_prepared_in_transaction(actor, opts) do
    stream_version = actor.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: stream_version,
             event_type: @definition_prepared,
             event_version: @event_version,
             data: %{
               "definition_version" => actor.definition_version,
               "definition_status" => "ready"
             },
             metadata: %{}
           }),
         :ok <- run_step(opts, :after_event),
         {:ok, prepared} <-
           update_actor(actor, %{definition_status: :ready, stream_version: stream_version}),
         :ok <- run_step(opts, :after_projection) do
      prepared
    end
  end

  defp archive_in_transaction(%Actor{enabled: true}, _opts), do: halt(:actor_must_be_disabled)

  defp archive_in_transaction(actor, opts) do
    stream_version = actor.stream_version + 1

    with {:ok, _event} <-
           create_event(%{
             subject_type: @subject_type,
             subject_id: actor.id,
             subject_version: stream_version,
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
        "definition_version" => 1,
        "definition_status" => "ready",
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
        StoredActor.canonical(actor)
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
    case Keyword.fetch(opts, :expected_stream_version) do
      :error ->
        :ok

      {:ok, expected} when expected + 1 == event.subject_version ->
        :ok

      {:ok, expected} ->
        halt({:actor_stream_version_conflict, event.subject_id, expected, event.subject_version})
    end
  end

  defp existing_actors([]), do: {:ok, %{}}

  defp existing_actors(ids) do
    Actor
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, actors} -> {:ok, Map.new(actors, &{&1.id, &1})}
      {:error, _error} = error -> error
    end
  end

  defp existing_streams([]), do: {:ok, %{}}

  defp existing_streams(ids) do
    ActorEvent
    |> Ash.Query.filter(subject_type == ^@subject_type and subject_id in ^ids)
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
    |> case do
      {:ok, events} ->
        {:ok, Map.new(events, &{&1.subject_id, &1.event_type})}

      {:error, _error} = error ->
        error
    end
  end

  defp import_actors(actors, existing_actors, existing_streams, opts) do
    Enum.reduce_while(actors, :ok, fn actor, :ok ->
      case Map.get(existing_actors, actor.id) do
        %Actor{definition_status: :reset_pending} ->
          {:halt, halt({:actor_import_failed, actor.id, :actor_definition_pending})}

        %Actor{} ->
          {:cont, :ok}

        nil ->
          case Map.get(existing_streams, actor.id) do
            nil ->
              case create_and_enable_in_transaction(actor, opts) do
                {:ok, _actor} -> {:cont, :ok}
                {:error, reason} -> {:halt, halt({:actor_import_failed, actor.id, reason})}
              end

            @archived ->
              {:cont, :ok}

            _event_type ->
              {:halt, halt({:actor_import_failed, actor.id, :actor_projection_missing})}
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

  defp read_definition_events(id) do
    ActorEvent
    |> Ash.Query.filter(
      subject_type: @subject_type,
      subject_id: id,
      event_type: [in: [@created, @revised]]
    )
    |> Ash.Query.sort([:subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp read_actor_events(id) do
    ActorEvent
    |> Ash.Query.filter(subject_type: @subject_type, subject_id: id)
    |> Ash.Query.sort([:subject_version, :id])
    |> Ash.read(domain: Domain, authorize?: false)
  end

  defp read_definition_event(id, definition_version) do
    case read_definition_events(id) do
      {:ok, events} ->
        case Enum.find(events, &(&1.data["definition_version"] == definition_version)) do
          nil -> halt({:actor_definition_not_found, id, definition_version})
          event -> {:ok, event}
        end

      {:error, error} ->
        halt(normalize_error(error))
    end
  end

  defp definition_history_values(events) do
    events
    |> Enum.reduce_while({:ok, [], 0, 0}, fn event, {:ok, values, last_definition, last_stream} ->
      case definition_history_value(event, last_definition, last_stream) do
        {:ok, value} ->
          {:cont, {:ok, [value | values], value.definition_version, value.stream_version}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, values, _definition_version, _stream_version} -> {:ok, Enum.reverse(values)}
      {:error, _reason} = error -> error
    end
  end

  defp definition_history_value(
         %ActorEvent{
           subject_version: 1,
           event_type: @created,
           data: %{"definition" => document, "definition_version" => 1},
           inserted_at: created_at
         },
         0,
         0
       )
       when is_map(document) do
    {:ok,
     %{
       definition_version: 1,
       stream_version: 1,
       document: document,
       created_at: created_at
     }}
  end

  defp definition_history_value(
         %ActorEvent{
           subject_version: stream_version,
           event_type: @revised,
           data:
             %{
               "definition" => document,
               "definition_version" => definition_version,
               "state_policy" => state_policy
             } = data,
           inserted_at: created_at
         },
         last_definition,
         last_stream
       )
       when is_map(document) and definition_version == last_definition + 1 and
              stream_version > last_stream and state_policy in ["preserve", "reset"] do
    value = %{
      definition_version: definition_version,
      stream_version: stream_version,
      document: document,
      created_at: created_at,
      state_policy: String.to_existing_atom(state_policy)
    }

    case Map.get(data, "restored_from_definition_version") do
      nil ->
        {:ok, value}

      restored_from
      when is_integer(restored_from) and restored_from > 0 and
             restored_from < definition_version ->
        {:ok, Map.put(value, :restored_from_definition_version, restored_from)}

      _invalid ->
        {:error, :invalid_actor_definition_history}
    end
  end

  defp definition_history_value(_event, _last_definition, _last_stream),
    do: {:error, :invalid_actor_definition_history}

  defp read_audit_actors do
    case Actor |> Ash.Query.sort(:id) |> read_actors() do
      {:ok, actors} -> {:ok, actors}
      {:error, reason} -> halt(reason)
    end
  end

  defp read_audit_events do
    case read_events() do
      {:ok, events} -> {:ok, events}
      {:error, reason} -> halt(normalize_error(reason))
    end
  end

  defp replay(events) do
    case Replay.replay(events) do
      {:ok, actors} -> {:ok, actors}
      {:error, reason} -> halt(reason)
    end
  end

  defp matching_projection(actors, replayed) do
    live = Enum.map(actors, &StoredActor.canonical/1)
    rebuilt = Enum.map(replayed, &StoredActor.canonical/1)

    if live == rebuilt, do: :ok, else: halt(:actor_projection_mismatch)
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

  defp public_event_value(event) do
    %{
      stream_version: event.subject_version,
      event_type: event.event_type,
      event_version: event.event_version,
      data: event.data,
      metadata: event.metadata,
      occurred_at: event.inserted_at
    }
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

  defp expected_stream_version(actor, opts) do
    case Keyword.fetch(opts, :expected_stream_version) do
      :error ->
        :ok

      {:ok, expected} when expected == actor.stream_version ->
        :ok

      {:ok, expected} ->
        halt({:actor_stream_version_conflict, actor.id, expected, actor.stream_version})
    end
  end

  defp definition_ready(%{definition_status: :ready}), do: :ok
  defp definition_ready(_actor), do: halt(:actor_definition_pending)

  defp actor_disabled(%{enabled: false}), do: :ok
  defp actor_disabled(_actor), do: halt(:actor_must_be_disabled)

  defp pending_definition(
         %{
           enabled: false,
           definition_status: :reset_pending,
           definition_version: definition_version
         },
         definition_version
       ),
       do: :ok

  defp pending_definition(%{definition_status: :reset_pending}, _version),
    do: halt(:actor_definition_version_conflict)

  defp pending_definition(_actor, _version), do: halt(:actor_definition_not_pending)

  defp definition_transition(opts) do
    case Keyword.get(opts, :state_policy, :preserve) do
      :preserve -> {:ok, :preserve, :ready}
      :reset -> {:ok, :reset, :reset_pending}
      policy -> halt({:unsupported_actor_state_policy, policy})
    end
  end

  defp matching_actor_id(id, id), do: :ok
  defp matching_actor_id(_expected, _actual), do: {:error, :actor_identity_mismatch}

  defp matching_restored_document(%ActorEvent{data: %{"definition" => document}}, document),
    do: :ok

  defp matching_restored_document(_event, _document),
    do: halt(:actor_definition_restore_conflict)

  defp revised_event_data(document, definition_version, definition_status, state_policy, opts) do
    %{
      "definition" => document,
      "definition_version" => definition_version,
      "definition_status" => Atom.to_string(definition_status),
      "state_policy" => Atom.to_string(state_policy)
    }
    |> maybe_put_event_value(
      "restored_from_definition_version",
      Keyword.get(opts, :restored_from_definition_version)
    )
  end

  defp maybe_put_event_value(data, _key, nil), do: data
  defp maybe_put_event_value(data, key, value), do: Map.put(data, key, value)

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

  defp valid_id?(id), do: byte_size(id) <= 64 and Regex.match?(~r/^[a-z][a-z0-9_-]*$/, id)
end
