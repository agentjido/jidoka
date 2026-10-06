defmodule Jidoka.Actors do
  @moduledoc """
  Owns durable Actor definitions and joins them to current Runtime observations.

  This context validates documents, stores desired runtime intent, derives
  trusted runtime values, prepares calls, and returns the public Actor view.
  `Jidoka.Runtime` remains the only owner of Jido topology and process work.
  """

  alias Jido.Agent.Authoring
  alias Jido.Signal
  alias Jidoka.Actors.{DerivedActor, Lowerer, Store, StoredActor}
  alias Jidoka.Library
  alias Jidoka.Runtime

  @type actor_status :: :saved | :pending | :dormant | :running | :unavailable
  @type stored_view :: %{
          required(:document) => map(),
          required(:version) => pos_integer(),
          required(:enabled) => boolean(),
          required(:activation) => :eager | :lazy
        }
  @type derived_view :: %{
          required(:contract) => map(),
          required(:operations) => [map()]
        }
  @type runtime_view :: %{
          required(:materialized) => boolean(),
          required(:running) => boolean(),
          required(:state) => map() | nil,
          required(:error) => map() | nil
        }
  @type actor_view :: %{
          required(:id) => String.t(),
          required(:name) => String.t(),
          required(:description) => String.t(),
          required(:source) => :data_defined,
          required(:status) => actor_status(),
          required(:stored) => stored_view(),
          required(:derived) => derived_view(),
          required(:runtime) => runtime_view()
        }

  @doc "Saves and starts one Actor."
  @spec create(map(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def create(attrs, opts \\ []) do
    with {:ok, saved} <- save(attrs, opts),
         do: start(saved.id, opts)
  end

  @doc "Validates and saves one Actor definition without changing Runtime."
  @spec save(map(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def save(attrs, opts \\ [])

  def save(attrs, opts) when is_list(opts) do
    if Keyword.keyword?(opts) do
      with {:ok, derived} <- Lowerer.lower(attrs, Keyword.take(opts, [:activation])),
           {:ok, actor} <- Store.save(derived) do
        view(actor, opts)
      end
    else
      Authoring.error("Actor save options must be a keyword list")
    end
  end

  def save(_attrs, _opts), do: Authoring.error("Actor save options must be a keyword list")

  @doc "Validates and returns the canonical form of one Actor document."
  @spec validate(map()) :: {:ok, map()} | {:error, term()}
  def validate(document) do
    with {:ok, derived} <- Lowerer.lower(document), do: {:ok, derived.document}
  end

  @doc "Imports each missing Actor from a complete document set."
  @spec import_missing([map()]) :: :ok | {:error, term()}
  def import_missing(documents) when is_list(documents) do
    with {:ok, derived} <- lower_documents(documents),
         :ok <- unique_derived_ids(derived),
         do: Store.import_missing(derived)
  end

  def import_missing(_documents),
    do: Authoring.error("Actor import requires a list of Actor documents")

  @doc "Commits start intent, reconciles all enabled Actors, and returns one Actor."
  @spec start(String.t(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def start(id, opts \\ [])

  def start(id, opts) when is_binary(id) and is_list(opts) do
    with {:ok, _actor} <- Store.start(id) do
      case reconcile(opts) do
        :ok -> get(id, opts)
        {:error, reason} -> {:error, {:actor_saved_but_not_materialized, id, reason}}
      end
    end
  end

  def start(_id, _opts), do: {:error, :actor_not_found}

  @doc "Reconciles the complete stored enabled set with Runtime."
  @spec reconcile(keyword()) :: :ok | {:error, term()}
  def reconcile(opts \\ []) when is_list(opts) do
    with {:ok, actors} <- Store.enabled(),
         {:ok, derived} <- derive_enabled(actors),
         do: Runtime.reconcile(derived, runtime_opts(opts))
  end

  @doc "Rebuilds the current Actor projection from Actor events."
  @spec rebuild_projection() ::
          {:ok, %{actors: non_neg_integer(), events: non_neg_integer()}} | {:error, term()}
  def rebuild_projection, do: Store.rebuild()

  @doc "Lists stored Actors with fresh derivations and Runtime observations."
  @spec list(keyword()) :: {:ok, [actor_view()]} | {:error, term()}
  def list(opts \\ []) do
    with {:ok, actors} <- Store.list(),
         {:ok, views} <- Authoring.traverse(actors, &view(&1, opts)),
         do: {:ok, views}
  end

  @doc "Returns one Actor with a fresh derivation and Runtime observation."
  @spec get(String.t(), keyword()) :: {:ok, actor_view()} | {:error, term()}
  def get(id, opts \\ [])

  def get(id, opts) when is_binary(id) do
    with {:ok, actor} <- Store.get(id),
         do: view(actor, opts)
  end

  def get(_id, _opts), do: {:error, :actor_not_found}

  @doc "Resolves one route, normalizes its input, and sends a trusted Signal to Runtime."
  @spec call(String.t(), String.t(), map(), keyword()) :: term() | {:error, term()}
  def call(id, signal_type, input, opts \\ [])

  def call(id, signal_type, input, opts)
      when is_binary(id) and is_binary(signal_type) and is_map(input) and is_list(opts) do
    with {:ok, %StoredActor{enabled: true} = actor} <- Store.get(id),
         {:ok, derived} <- Lowerer.lower(actor),
         {:ok, route} <- route(StoredActor.document(actor), signal_type),
         {:ok, input} <-
           Library.normalize_input(route["action_id"], input, route["defaults"] || %{}),
         {:ok, signal} <- Signal.new(signal_type, input, source: "/jidoka") do
      Runtime.call(derived, signal, runtime_opts(opts))
    else
      {:ok, %StoredActor{}} -> {:error, :actor_not_found}
      {:error, _reason} = error -> error
    end
  end

  def call(_id, _signal_type, _input, _opts),
    do: Authoring.error("Actor call requires string identity, string signal type, and map input")

  defp route(%{"routes" => routes}, signal_type) when is_list(routes) do
    case Enum.find(routes, &(&1["signal_type"] == signal_type)) do
      nil -> {:error, :unknown_signal_type}
      route -> {:ok, route}
    end
  end

  defp route(_document, _signal_type), do: Authoring.error("Stored Actor routes are invalid")

  defp view(%StoredActor{} = actor, opts) do
    with {:ok, derived} <- Lowerer.lower(actor) do
      observation = observe(derived, opts)
      {:ok, join(actor, derived, observation)}
    else
      {:error, reason} -> {:error, {:invalid_actor_projection, actor.id, reason}}
    end
  end

  defp observe(%DerivedActor{} = derived, opts) do
    case Runtime.observe(derived, runtime_opts(opts)) do
      observation when is_map(observation) -> observation
      {:error, reason} -> %{materialized: false, running: false, state: nil, error: reason}
    end
  end

  defp join(%StoredActor{} = stored, %DerivedActor{} = derived, observation) do
    runtime_error = joined_runtime_error(stored, observation)

    %{
      id: stored.id,
      name: stored.name,
      description: stored.description,
      source: :data_defined,
      status: actor_status(stored.enabled, observation, runtime_error),
      stored: %{
        document: derived.document,
        version: stored.version,
        enabled: stored.enabled,
        activation: stored.activation
      },
      derived: %{
        contract: derived.contract,
        operations: derived.operations
      },
      runtime: %{
        materialized: observation.materialized,
        running: observation.running,
        state: observation.state,
        error: public_error(runtime_error)
      }
    }
  end

  defp joined_runtime_error(%StoredActor{enabled: false, id: id}, %{
         materialized: true,
         error: nil
       }),
       do: {:actor_disabled_member, id}

  defp joined_runtime_error(_stored, observation), do: observation.error

  defp actor_status(_enabled, _observation, error) when not is_nil(error), do: :unavailable
  defp actor_status(false, %{materialized: false}, nil), do: :saved
  defp actor_status(false, %{materialized: true}, nil), do: :unavailable
  defp actor_status(true, %{materialized: false}, nil), do: :pending
  defp actor_status(true, %{materialized: true, running: false}, nil), do: :dormant
  defp actor_status(true, %{materialized: true, running: true}, nil), do: :running

  defp lower_documents(documents) do
    Enum.reduce_while(documents, {:ok, []}, fn document, {:ok, derived} ->
      case Lowerer.lower(document) do
        {:ok, actor} ->
          {:cont, {:ok, [actor | derived]}}

        {:error, reason} ->
          {:halt, {:error, {:invalid_actor_document, document_id(document), reason}}}
      end
    end)
    |> case do
      {:ok, derived} -> {:ok, Enum.reverse(derived)}
      {:error, _reason} = error -> error
    end
  end

  defp unique_derived_ids(derived) do
    duplicates =
      derived
      |> Enum.map(& &1.id)
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    if duplicates == [], do: :ok, else: {:error, {:duplicate_actor_ids, duplicates}}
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

  defp runtime_opts(opts),
    do: Keyword.take(opts, [:jido, :topology_id, :timeout, :on_step, :context])

  defp public_error(nil), do: nil
  defp public_error(reason), do: %{"code" => error_code(reason)}

  defp error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp error_code({code, _details}) when is_atom(code), do: Atom.to_string(code)
  defp error_code(_reason), do: "unavailable"
end
