defmodule Jidoka.Actors do
  @moduledoc """
  Runs data-defined Actor use cases against the root topology.

  This context records accepted definition events, maintains the rebuildable
  Actor projection, and joins desired product state to the Jido runtime. Jido
  owns live processes, accepted topology targets, and runtime checkpoints.
  """

  alias Jido.Agent.Authoring
  alias Jido.Signal
  alias Jidoka.Library
  alias Jidoka.Runtime
  alias Jidoka.Actors.{Lowerer, Store, StoredActor}

  @type actor_status :: :saved | :dormant | :running | :unavailable
  @type actor_view :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          required(:description) => String.t(),
          required(:source) => :data_defined,
          required(:status) => actor_status(),
          required(:document) => map(),
          required(:contract) => map(),
          required(:schema) => map(),
          required(:initial_state) => map(),
          required(:state) => map() | nil,
          required(:metadata) => map(),
          required(:operations) => [map()],
          required(:enabled) => boolean(),
          required(:activation) => :eager | :lazy,
          required(:error) => map() | nil
        }

  @doc "Saves and starts one Actor. A tagged error states when only persistence succeeded."
  @spec create(map(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def create(attrs, opts \\ []) do
    with {:ok, saved} <- save(attrs, opts) do
      case start(saved.id, opts) do
        {:ok, _actor} = ok -> ok
        {:error, reason} -> {:error, {:actor_saved_but_not_materialized, saved.id, reason}}
      end
    end
  end

  @doc "Validates and saves one Actor definition without changing the runtime."
  @spec save(map(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def save(attrs, opts \\ [])

  def save(attrs, opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      with {:ok, derived} <- Lowerer.lower(attrs, Keyword.take(opts, [:activation])),
           {:ok, actor} <- Store.save(derived),
           do: actor_view(actor)
    else
      Authoring.error("Actor save options must be a keyword list")
    end
  end

  def save(_attrs, _opts), do: Authoring.error("Actor save options must be a keyword list")

  @doc "Validates and returns the canonical form of one Actor document."
  @spec validate(map()) :: {:ok, map()} | {:error, term()}
  def validate(document) do
    with {:ok, lowering} <- Lowerer.lower(document), do: {:ok, lowering.document}
  end

  @doc "Imports and starts each missing Actor from a complete document set."
  @spec import_missing([map()]) :: :ok | {:error, term()}
  def import_missing(documents) when is_list(documents) do
    with {:ok, lowerings} <- lower_documents(documents),
         :ok <- unique_lowering_ids(lowerings),
         :ok <- Store.import_missing(lowerings) do
      :ok
    else
      {:error, _reason} = error -> error
    end
  end

  def import_missing(_documents),
    do: Authoring.error("Actor import requires a list of Actor documents")

  @doc "Records start intent, materializes saved definitions, and returns one Actor."
  @spec start(String.t(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def start(id, opts \\ [])

  def start(id, opts) when is_binary(id) and is_list(opts) do
    with {:ok, _actor} <- Store.start(id),
         :ok <- load(opts) do
      get(id, opts)
    end
  end

  def start(_id, _opts), do: {:error, :actor_not_found}

  @doc "Loads enabled Actor definitions into one running topology."
  @spec load(keyword()) :: :ok | {:error, term()}
  def load(opts \\ []) when is_list(opts) do
    with {:ok, actors} <- Store.enabled(),
         {:ok, derived} <- derive_enabled(actors),
         do: Runtime.reconcile(derived, runtime_opts(opts))
  end

  @doc "Rebuilds the current Actor projection from Actor events."
  @spec rebuild_projection() ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_projection, do: Store.rebuild()

  @doc "Lists the stored Actors and their current runtime status."
  @spec list(keyword()) :: {:ok, [actor_view()]} | {:error, term()}
  def list(opts \\ []) do
    with {:ok, actors} <- Store.list(),
         {:ok, views} <- Authoring.traverse(actors, &view(&1, opts)) do
      {:ok, views}
    else
      {:error, :actor_storage_error} = error -> error
      {:error, _reason} = error -> error
    end
  end

  @doc "Returns one stored Actor and its current runtime status."
  @spec get(String.t(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def get(id, opts \\ [])

  def get(id, opts) when is_binary(id) do
    with {:ok, actor} <- Store.get(id),
         {:ok, view} <- view(actor, opts) do
      {:ok, view}
    else
      {:error, :actor_not_found} -> {:error, :actor_not_found}
      {:error, :actor_storage_error} = error -> error
      {:error, _reason} = error -> error
    end
  end

  def get(_id, _opts), do: {:error, :actor_not_found}

  @doc "Validates Action input and sends one Signal to a running Actor."
  @spec call(String.t(), String.t(), map(), keyword()) ::
          term() | {:error, term()}
  def call(id, signal_type, input, opts \\ [])

  def call(id, signal_type, input, opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input) and is_list(opts) do
    with {:ok, %StoredActor{enabled: true} = actor} <- Store.get(id),
         {:ok, derived} <- Lowerer.lower(actor),
         {:ok, route} <- route(StoredActor.document(actor), signal_type),
         {:ok, input} <-
           Library.normalize_input(
             route["action_id"],
             input,
             route["defaults"] || %{}
           ),
         {:ok, signal} <- Signal.new(signal_type, input, source: "/jidoka") do
      Runtime.call(derived, signal, runtime_opts(opts))
    else
      {:ok, %StoredActor{}} -> {:error, :actor_not_found}
      {:error, _reason} = error -> error
    end
  end

  def call(_id, _signal_type, _input, _opts),
    do: Authoring.error("Actor call requires string identity, string signal type, and map input")

  @doc "Returns the public status of the root Actor topology."
  @spec status(keyword()) :: map() | {:error, term()}
  def status(opts \\ []) do
    case Runtime.status(runtime_opts(opts)) do
      status when is_map(status) -> public_status(status)
      {:error, reason} -> topology_error(reason)
    end
  end

  defp route(%{"routes" => routes}, signal_type) when is_list(routes) do
    case Enum.find(routes, &(&1["signal_type"] == signal_type)) do
      nil -> {:error, :unknown_signal_type}
      route -> {:ok, route}
    end
  end

  defp route(_document, _signal_type), do: Authoring.error("Stored Actor routes are invalid")

  defp view(actor, opts) do
    with {:ok, derived} <- Lowerer.lower(actor),
         observation when is_map(observation) <- Runtime.observe(derived, runtime_opts(opts)) do
      actor_view(actor,
        running?: observation.running,
        materialized?: observation.materialized,
        state: observation.state,
        error: observation_error(observation.error)
      )
    else
      {:error, reason} -> {:error, {:invalid_actor_projection, actor.id, reason}}
    end
  end

  defp actor_view(%StoredActor{} = actor, opts \\ []) do
    with {:ok, derived} <- Lowerer.lower(actor) do
      error = Keyword.get(opts, :error)
      contract = derived.contract

      {:ok,
       %{
         id: actor.id,
         name: actor.name,
         description: actor.description,
         source: :data_defined,
         status:
           actor_status(
             Keyword.get(opts, :running?, false),
             Keyword.get(opts, :materialized?, false),
             error
           ),
         document: derived.document,
         contract: contract,
         schema: contract["schema"],
         initial_state: derived.document["initial_state"],
         state: Keyword.get(opts, :state),
         metadata: derived.document["metadata"],
         operations: derived.operations,
         enabled: actor.enabled,
         activation: actor.activation,
         error: error
       }}
    else
      {:error, reason} -> {:error, {:invalid_actor_projection, actor.id, reason}}
    end
  end

  defp lower_documents(documents) do
    Enum.reduce_while(documents, {:ok, []}, fn document, {:ok, lowerings} ->
      case Lowerer.lower(document) do
        {:ok, lowering} ->
          {:cont, {:ok, [lowering | lowerings]}}

        {:error, reason} ->
          {:halt, {:error, {:invalid_actor_document, document_id(document), reason}}}
      end
    end)
    |> case do
      {:ok, lowerings} -> {:ok, Enum.reverse(lowerings)}
      {:error, _reason} = error -> error
    end
  end

  defp unique_lowering_ids(lowerings) do
    duplicates =
      lowerings
      |> Enum.map(& &1.id)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [],
      do: :ok,
      else: {:error, {:duplicate_actor_ids, duplicates}}
  end

  defp document_id(document) when is_map(document), do: document["id"]
  defp document_id(_document), do: nil

  defp derive_enabled(actors) do
    Enum.reduce_while(actors, {:ok, []}, fn actor, {:ok, derived} ->
      case Lowerer.lower(actor) do
        {:ok, value} -> {:cont, {:ok, [value | derived]}}
        {:error, reason} -> {:halt, {:error, {:invalid_actor_projection, actor.id, reason}}}
      end
    end)
    |> case do
      {:ok, derived} -> {:ok, Enum.reverse(derived)}
      {:error, _reason} = error -> error
    end
  end

  defp actor_status(_running?, _materialized?, error) when not is_nil(error),
    do: :unavailable

  defp actor_status(true, _materialized?, nil), do: :running
  defp actor_status(false, true, nil), do: :dormant
  defp actor_status(false, false, nil), do: :saved

  defp runtime_opts(opts),
    do: Keyword.take(opts, [:jido, :topology_id, :timeout, :on_step, :context])

  defp public_status(status) do
    %{
      "status" => Atom.to_string(status.status),
      "ready" => status.status == :ready,
      "activation" => Atom.to_string(status.activation),
      "actors" => status.agents,
      "active_members" => status.active_members,
      "dormant_members" => status.dormant_members,
      "target_revision" => status.target_revision,
      "last_error" => member_error(status)
    }
  end

  defp member_error(%{restore_error: reason}) when not is_nil(reason),
    do: %{"code" => error_code(reason)}

  defp member_error(%{errors: errors}) when map_size(errors) > 0,
    do: %{"code" => "member_unavailable"}

  defp member_error(_status), do: nil

  defp observation_error(nil), do: nil
  defp observation_error(reason), do: %{"code" => error_code(reason)}

  defp topology_error(reason),
    do: {:error, %{"code" => "topology_unavailable", "reason" => error_code(reason)}}

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)
  defp error_code(_reason), do: "unavailable"
end
