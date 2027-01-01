defmodule Jidoka do
  use Boundary,
    deps: [],
    exports: [
      Accounts,
      Accounts.Scope,
      Accounts.Token,
      Accounts.User,
      Agents,
      Agents.Actions.RunLua,
      Agents.Declarations,
      Authentication,
      Chat,
      Inference,
      Inference.Assessment,
      Inference.Usage.StreamTracker,
      Jido,
      Mailer,
      Migrator,
      Onboarding,
      Realm,
      Realm.Handle,
      Release,
      Repo.Postgres,
      Repo.Sqlite,
      Runtime,
      Runtime.DecisionPolicy,
      Settings,
      Startup,
      Storage,
      Storage.Resource,
      System,
      Vault
    ]

  @moduledoc """
  The transport-neutral public API for Jidoka.
  """

  alias Jidoka.Onboarding

  @typedoc "The public fields of one Flow wait. Deadlines use Unix milliseconds."
  @type operation_wait :: %{
          id: String.t(),
          turn_id: String.t(),
          path: [String.t()],
          events: [String.t()],
          deadline: integer() | nil
        }

  @typedoc "A tracked request. Only a closed Session supplies a final result."
  @type operation :: %{
          id: String.t(),
          agent_id: String.t(),
          definition_id: String.t(),
          definition_version: pos_integer(),
          turn_id: String.t(),
          status: :reserved | :running | :waiting | :unknown | :completed | :failed,
          waits: [operation_wait()],
          result: map() | nil
        }

  @typedoc "A stable instance binding to one saved revision."
  @type agent_instance :: %{
          agent_id: String.t(),
          address: Jido.Agent.Address.t(),
          definition_id: String.t(),
          definition_version: pos_integer()
        }

  @typedoc "A read-only view of an instance and the latest known work at its Address."
  @type instance_status :: %{
          agent_id: String.t(),
          definition_id: String.t(),
          definition_version: pos_integer(),
          turn_id: String.t() | nil,
          session_id: String.t() | nil,
          work_state: :idle | :running | :waiting | :completed | :failed | :unknown,
          residency: :active | :passivated | :activating | :passivating | :unavailable,
          waits: [operation_wait()],
          next_wake: integer() | nil,
          last_outcome: String.t() | nil
        }

  @doc "Returns the stable IDs and Jido Agent modules owned by this host."
  @callback agents() :: [{String.t(), module()}]

  @doc "Defines a host runtime child for the single embedded Jidoka instance."
  defmacro __using__(opts) do
    otp_app = Keyword.fetch!(opts, :otp_app)

    unless is_atom(otp_app) and otp_app not in [nil, true, false] do
      raise ArgumentError, "use Jidoka requires an atom for :otp_app"
    end

    quote do
      @behaviour Jidoka

      @impl Jidoka
      def agents, do: []

      defoverridable agents: 0

      @doc false
      def child_spec(opts) do
        %{
          id: __MODULE__,
          start: {__MODULE__, :start_link, [opts]},
          type: :supervisor
        }
      end

      @doc "Starts Jidoka under the host supervisor."
      def start_link(opts) do
        Jidoka.Supervisor.start_link(
          Keyword.put(opts, :host_declarations, {__MODULE__, unquote(otp_app)})
        )
      end
    end
  end

  @doc "Binds the authorized account of a Phoenix host to the owner."
  defdelegate bind_host_owner(namespace, subject, owner_email), to: Jidoka.Accounts

  @doc "Withdraws host access and all Link credentials issued through that binding."
  defdelegate revoke_host_owner(namespace, subject), to: Jidoka.Accounts

  @doc "Creates a durable Realm definition."
  defdelegate create_realm(id, config \\ %{}, opts \\ []), to: Jidoka.Realm, as: :create

  @doc "Creates a reusable Realm Profile."
  defdelegate create_realm_profile(id, name, provider, config \\ %{}),
    to: Jidoka.Realm,
    as: :create_profile

  @doc "Reads a Realm Profile."
  defdelegate get_realm_profile(id), to: Jidoka.Realm, as: :get_profile

  @doc "Lists Realm Profiles."
  defdelegate list_realm_profiles(), to: Jidoka.Realm, as: :list_profiles

  @doc "Updates a named Realm Profile for future opens and bindings."
  defdelegate update_realm_profile(id, name, config), to: Jidoka.Realm, as: :update_profile

  @doc "Reads a durable Realm definition."
  defdelegate get_realm(id), to: Jidoka.Realm, as: :get

  @doc "Lists all Realm definitions, including archived Realms."
  defdelegate list_realms(), to: Jidoka.Realm, as: :list

  @doc "Replaces the configuration for future Realm opens and bindings."
  defdelegate update_realm(id, config), to: Jidoka.Realm, as: :update

  @doc "Archives a Realm and preserves its files."
  defdelegate archive_realm(id), to: Jidoka.Realm, as: :archive

  @doc "Restores access to an archived Realm."
  defdelegate restore_realm(id), to: Jidoka.Realm, as: :restore

  @doc "Stores the first revision of an Agent definition."
  @spec create_agent(map()) :: {:ok, Jidoka.Agents.revision()} | {:error, term()}
  defdelegate create_agent(document), to: Jidoka.Agents, as: :create

  @doc "Builds and stores the first revision of a basic chat Agent."
  defdelegate create_chat_agent(fields), to: Jidoka.Agents, as: :create_chat

  @doc """
  Runs one saved Agent and returns the committed outcome.

  Text uses the Agent's AI request route. Each call starts a fresh Session.
  Pass the same `turn_id: id` and text to recover a previous request.
  A custom Jido Signal supplies its own ID and requires a reply route.
  """
  @spec run(String.t(), String.t() | Jido.Signal.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defdelegate run(agent_id, input, opts \\ []), to: Jidoka.Runtime

  @doc """
  Tracks a host request through Flow waits and final Session storage.

  Pass `wait: milliseconds` to get the current state after that time while the
  work continues. Read it later with `get_operation/2`.

  Use the Signal ID (or a text request's `turn_id`) for retries. The returned
  `id` addresses this operation across restarts. Only a trusted host may start
  or read operations. An unknown outcome is not permission to resubmit.
  """
  @spec start_operation(String.t(), String.t() | Jido.Signal.t(), keyword()) ::
          {:ok, operation()} | {:error, term()}
  defdelegate start_operation(agent, input, opts \\ []), to: Jidoka.Runtime

  @doc "Recovers a tracked operation and its saved result without submitting new work."
  @spec get_operation(String.t()) :: {:ok, operation()} | {:error, term()}
  defdelegate get_operation(id), to: Jidoka.Runtime

  @doc """
  Reads a tracked operation. Pass `wait: false` to get the indexed state at
  once while a Turn of the same Agent runs.
  """
  @spec get_operation(String.t(), keyword()) :: {:ok, operation()} | {:error, term()}
  defdelegate get_operation(id, opts), to: Jidoka.Runtime

  @doc """
  Cancels a tracked operation that has not finished and saves the outcome.

  A finished operation returns `{:error, :operation_finished}`.
  """
  @spec cancel_operation(String.t()) :: {:ok, operation()} | {:error, term()}
  defdelegate cancel_operation(id), to: Jidoka.Runtime

  @doc """
  Lists what one tracked operation recorded in its Session, in order: model
  calls, tool calls, reviews and results. Payloads are left out.
  """
  @spec get_operation_trace(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_operation_trace(id), to: Jidoka.Runtime, as: :operation_trace

  @doc """
  Subscribes the caller to one Agent's tracked operations. The caller gets
  `{:jidoka, :agent_work_changed, agent_id, operation_id}` when an operation
  starts to wait and when its outcome is saved.
  """
  defdelegate subscribe_agent_work(agent), to: Jidoka.Runtime, as: :subscribe_work

  @doc "Removes the caller's subscription to one Agent's tracked operations."
  defdelegate unsubscribe_agent_work(agent), to: Jidoka.Runtime, as: :unsubscribe_work

  @doc "Lists open human decisions permitted by the configured host decision policy."
  @spec list_decisions(term()) ::
          {:ok, [Jidoka.Runtime.DecisionPolicy.decision()]} | {:error, term()}
  defdelegate list_decisions(caller), to: Jidoka.Runtime

  @doc "Answers the exact decision returned by list_decisions/1 after a fresh policy check."
  @spec answer_decision(term(), Jidoka.Runtime.DecisionPolicy.decision(), String.t()) ::
          :ok | {:error, term()}
  defdelegate answer_decision(caller, decision, choice), to: Jidoka.Runtime

  @doc """
  Answers a decision and waits at most `wait: milliseconds` for the work to
  wait again or finish. Returns `{:ok, :pending}` when the work still runs.
  """
  @spec answer_decision(term(), Jidoka.Runtime.DecisionPolicy.decision(), String.t(), keyword()) ::
          :ok | {:ok, :pending} | {:error, term()}
  defdelegate answer_decision(caller, decision, choice, opts), to: Jidoka.Runtime

  @doc """
  Returns the tool call that a review decision from `list_decisions/1` would
  approve: the tool, its arguments and when the review expires.
  """
  @spec get_decision_proposal(term(), Jidoka.Runtime.DecisionPolicy.decision()) ::
          {:ok, %{tool: String.t(), arguments: map(), expires_at_ms: integer()}}
          | {:error, term()}
  defdelegate get_decision_proposal(caller, decision), to: Jidoka.Runtime, as: :decision_proposal

  @doc """
  Returns the Agent ID for a host key without creating or starting an instance.

  Use this ID as the primary key of an AshJido.State row. Pass the original
  key to `create_agent_instance/3`.
  """
  @spec agent_instance_id(String.t()) :: {:ok, String.t()} | {:error, :invalid_instance_key}
  defdelegate agent_instance_id(key), to: Jidoka.Runtime

  @doc """
  Creates an independent Agent at a stable key for a trusted host.
  Supply the exact definition_version and optional initial state. Use the
  returned agent_id in run/3, start_operation/3 and list_headless_sessions/2.
  """
  @spec create_agent_instance(String.t(), String.t(), keyword()) ::
          {:ok, agent_instance()} | {:error, term()}
  defdelegate create_agent_instance(definition, key, opts), to: Jidoka.Runtime

  @doc """
  Lists the owner's instances by Agent ID. Filter by `:definition_id`,
  `:definition_version` and `:work_state`. Use `:limit` for a page of 1 to
  100 rows. Supply the same filters and `after: page.next` for the next page.
  """
  @spec list_agent_instances(term(), keyword()) ::
          {:ok, %{instances: [instance_status()], next: String.t() | nil}} | {:error, term()}
  def list_agent_instances(caller, opts \\ []) do
    with {:ok, _} <- current_owner(caller), do: Jidoka.Runtime.list_agent_instances(opts)
  end

  @doc "Reads one durable instance for the owner without activating it."
  @spec get_agent_instance(term(), String.t()) :: {:ok, instance_status()} | {:error, term()}
  def get_agent_instance(caller, id) do
    with {:ok, _} <- current_owner(caller), do: Jidoka.Runtime.get_agent_instance(id)
  end

  @doc "Starts a saved Agent revision and waits for Runtime readiness."
  defdelegate activate_agent(id, opts), to: Jidoka.Runtime

  @doc "Reads the Agent's saved revision and current Runtime residency."
  defdelegate agent_runtime_status(id), to: Jidoka.Runtime, as: :agent_status

  @doc "Lists the saved headless sessions for one Agent, newest first."
  defdelegate list_headless_sessions(agent, opts), to: Jidoka.Runtime, as: :headless_sessions

  @doc "Subscribes the caller to new saved headless runs for one Agent."
  defdelegate subscribe_agent_runs(agent), to: Jidoka.Runtime, as: :subscribe_headless_runs

  @doc "Starts a test of a saved Agent revision. A retry reuses the stored input."
  def start_agent_test(caller, agent, request) do
    with {:ok, owner} <- current_owner(caller),
         do: Jidoka.Runtime.start_test(owner, agent, request)
  end

  @doc "Reads a test result for the selected Agent and current owner."
  def get_agent_test(caller, agent, run) do
    with {:ok, owner} <- current_owner(caller),
         do: Jidoka.Runtime.get_test(owner, agent, run)
  end

  @doc "Reads the model and instructions for a testable Agent."
  def agent_test_profile(caller, agent) do
    with {:ok, _owner} <- current_owner(caller),
         {:ok, revision} <- Jidoka.Agents.get(agent),
         {:ok, profile} <- Jidoka.Agents.test_profile(revision.document) do
      {:ok, Map.put(profile, :revision, revision.definition_version)}
    end
  end

  @doc "Saves a correction to the model or instructions of a testable Agent."
  def revise_agent_test_profile(caller, agent, version, %{"model" => model, "prompt" => prompt}) do
    with {:ok, %{revision: ^version}} <- agent_test_profile(caller, agent),
         {:ok, preview} <-
           preview_agent_definition({:edit, agent, %{"model" => model, "prompt" => prompt}}),
         {:ok, _profile} <- Jidoka.Agents.test_profile(preview.document) do
      revise_agent_fields(caller, agent, version, %{"model" => model, "prompt" => prompt})
    else
      {:ok, %{revision: current}} -> {:error, {:agent_stream_conflict, current}}
      {:error, _reason} = error -> error
    end
  end

  def revise_agent_test_profile(_caller, _agent, _version, _fields), do: {:error, :invalid_input}

  @doc "Reads the current stored revision of an Agent definition."
  @spec get_agent_definition(String.t()) :: {:ok, Jidoka.Agents.revision()} | {:error, term()}
  defdelegate get_agent_definition(id), to: Jidoka.Agents, as: :get

  @doc "Reads the editable fields and revision of the owner's Agent definition."
  def agent_editor(caller, id) do
    with {:ok, _owner} <- current_owner(caller),
         {:ok, editor} <- Jidoka.Agents.editor(id) do
      {:ok, Map.put(editor, :live_revision, live_agent_revision(id))}
    end
  end

  defp live_agent_revision(id) do
    case agent_runtime_status(id) do
      {:ok, %{residency: :active, definition_version: version}} -> version
      _unavailable -> nil
    end
  end

  @doc "Saves the owner's field edits against an exact saved Agent revision."
  def revise_agent_fields(caller, id, version, fields) do
    with {:ok, _owner} <- current_owner(caller),
         true <- is_map(fields),
         {selected, edits} = Map.pop(fields, "inference_connection_id", :keep),
         {:ok, account} <- Jidoka.Inference.selection(id, selected) do
      Jidoka.Agents.revise_fields(id, version, edits, account)
    else
      false -> {:error, :invalid_input}
      error -> error
    end
  end

  @doc "Lists the current stored revision of each Agent definition."
  @spec list_agent_definitions() :: {:ok, [Jidoka.Agents.revision()]} | {:error, term()}
  defdelegate list_agent_definitions(), to: Jidoka.Agents, as: :list

  @doc "Validates a new, edited, or complete Agent document without writing it."
  @spec preview_agent_definition(tuple()) :: {:ok, map()} | {:error, term()}
  defdelegate preview_agent_definition(request), to: Jidoka.Agents, as: :preview

  @doc "Stores a replacement document at the next stream version."
  @spec revise_agent(String.t(), map(), keyword()) ::
          {:ok, Jidoka.Agents.revision()} | {:error, term()}
  defdelegate revise_agent(id, document, opts), to: Jidoka.Agents, as: :revise

  @doc "Lists the accepted revisions from oldest to newest."
  @spec agent_definition_history(String.t()) ::
          {:ok, [Jidoka.Agents.revision()]} | {:error, term()}
  defdelegate agent_definition_history(id), to: Jidoka.Agents, as: :history

  @doc "Copies an earlier definition to a new revision."
  @spec restore_agent(String.t(), pos_integer(), keyword()) ::
          {:ok, Jidoka.Agents.revision()} | {:error, term()}
  defdelegate restore_agent(id, version, opts), to: Jidoka.Agents, as: :restore

  @doc "Returns the reserved ID of the built-in Operator."
  defdelegate operator_id(), to: Jidoka.Agents

  @doc "Lists skills the Operator can use in the owner's private Chat."
  defdelegate operator_skills(), to: Jidoka.Runtime

  @doc "Saves the built-in Operator's model and reasoning effort."
  defdelegate configure_operator_model(model, effort), to: Jidoka.Agents

  @doc "Saves a built-in template's model and reasoning effort."
  defdelegate configure_template_model(id, model, effort), to: Jidoka.Agents

  @doc "Reads the saved and base Operator revisions."
  defdelegate operator_version(), to: Jidoka.Agents

  @doc "Restores the Operator's setup settings in a new revision."
  defdelegate reset_operator(expected_stream_version), to: Jidoka.Agents

  @doc "Activates the expected saved Operator revision, replacing an older idle instance."
  defdelegate activate_operator(expected_version), to: Jidoka.Runtime

  @doc "Lists the declared Agent schedules and the owner's delivery settings."
  def agent_schedules(caller) do
    with {:ok, owner} <- current_owner(caller), do: Jidoka.Runtime.agent_schedules(owner)
  end

  @doc "Enables or disables delivery of one saved Agent schedule for the owner."
  def set_agent_schedule(caller, agent, schedule, enabled?, version) do
    with {:ok, owner} <- current_owner(caller),
         do: Jidoka.Runtime.set_agent_schedule(owner, agent, schedule, enabled?, version)
  end

  @doc "Lists recent Operator Chat sessions."
  def recent_operator_sessions, do: Jidoka.Chat.recent_agent_sessions(operator_id())

  @doc "Reads the saved events for an Operator session."
  def operator_session_trace(session_id),
    do: Jidoka.Runtime.session_trace(operator_id(), session_id)

  @doc "Returns the first-run setup status for the caller."
  defdelegate onboarding_status(user), to: Onboarding, as: :status

  @doc "Checks whether the caller can use a first-run surface."
  defdelegate onboarding_access(surface, user), to: Onboarding, as: :access

  @doc "Lists text model choices for first-run setup."
  defdelegate scan_onboarding_models(user, opts), to: Onboarding, as: :scan

  @doc "Lists provider status for the owner during setup."
  defdelegate onboarding_providers(user), to: Onboarding, as: :providers

  @doc "Saves a provider credential during owner setup."
  defdelegate put_onboarding_credential(user, provider, key), to: Onboarding, as: :put_credential

  @doc "Saves the Operator name that the owner chose during onboarding."
  defdelegate put_onboarding_name(user, name), to: Onboarding, as: :put_name

  @doc "Claims the owner on a local device. The caller verifies local access."
  defdelegate claim_local_owner(name, email), to: Onboarding

  @doc "Verifies the selected model and installs the Operator."
  defdelegate finish_onboarding(user, name, model, opts), to: Onboarding, as: :finish

  @doc """
  Searches Agent templates, capabilities, and available models.

  Accepts a string-keyed map with `query`, `kind`, `available`,
  `assignable_to_agent`, `limit`, and `offset`. Every word in `query` must
  match the ID, label, description, or tags. Search ignores case.

  Use `%{"kind" => "agent"}` to find templates. Other kinds are `action`,
  `atom`, `flow`, `model`, `plugin`, `profile`, `schema`, and `skill`.
  Pass `next_offset` with the same filters to read the next page. The default
  limit is 20 and the maximum is 100.

  Catalog results include a `key` for `capability/1`, which returns full
  metadata and schemas. Model results include a concrete model ID.
  """
  @spec agent_authoring_options(map()) ::
          {:ok, Jidoka.Agents.authoring_page()} | {:error, :invalid_agent_authoring_options}
  def agent_authoring_options(params \\ %{}) do
    models =
      if is_map(params) and not is_struct(params) and Map.get(params, "kind") in [nil, "model"] do
        Jidoka.Inference.available_models()
      else
        []
      end

    Jidoka.Agents.authoring_options(params, models)
  end

  @doc "Lists the owner's inference accounts without credentials."
  def inference_connections(caller) do
    with {:ok, _owner} <- current_owner(caller), do: Jidoka.Inference.connections()
  end

  @doc "Creates an encrypted connection for one model."
  def create_inference_connection(caller, attrs) do
    with {:ok, _owner} <- current_owner(caller), do: Jidoka.Inference.create_connection(attrs)
  end

  @doc "Replaces a connection key without changing the saved model or ID."
  def rotate_inference_connection(caller, id, key) do
    with {:ok, _owner} <- current_owner(caller), do: Jidoka.Inference.rotate_connection(id, key)
  end

  @doc "Removes an account. Revisions that refer to it cannot use another key."
  def revoke_inference_connection(caller, id) do
    with {:ok, _owner} <- current_owner(caller), do: Jidoka.Inference.revoke_connection(id)
  end

  @doc "Lists provider credential status and display information."
  @spec inference_provider_statuses() :: [map()]
  defdelegate inference_provider_statuses(), to: Jidoka.Inference, as: :provider_statuses

  @doc "Saves a provider API key."
  @spec put_inference_provider_credential(String.t(), String.t()) :: :ok | {:error, term()}
  defdelegate put_inference_provider_credential(provider_id, api_key),
    to: Jidoka.Inference,
    as: :put_provider_credential

  @doc "Deletes a saved provider API key."
  @spec delete_inference_provider_credential(String.t()) :: :ok | {:error, term()}
  defdelegate delete_inference_provider_credential(provider_id),
    to: Jidoka.Inference,
    as: :delete_provider_credential

  @doc "Copies provider keys from the environment into encrypted storage."
  @spec import_inference_environment_credentials() :: {:ok, [atom()]} | {:error, term()}
  defdelegate import_inference_environment_credentials(),
    to: Jidoka.Inference,
    as: :import_environment_credentials

  @doc "Scans inference connections or local server inventory."
  @spec scan_inference(keyword()) :: Jidoka.Inference.Assessment.t()
  defdelegate scan_inference(opts \\ []), to: Jidoka.Inference, as: :scan

  @doc "Lists model aliases from Settings."
  defdelegate inference_model_aliases(opts \\ []), to: Jidoka.Inference, as: :list_model_aliases

  @doc "Saves a model alias in Settings."
  defdelegate put_inference_model_alias(name, model, opts \\ []),
    to: Jidoka.Inference,
    as: :configure_model

  @doc "Deletes a model alias from Settings."
  defdelegate delete_inference_model_alias(name, opts \\ []),
    to: Jidoka.Inference,
    as: :delete_model_alias

  @doc "Lists the configured models that can transcribe dictation."
  defdelegate dictation_options(), to: Jidoka.Inference

  @doc "Returns the active dictation model and provider."
  defdelegate dictation_model(), to: Jidoka.Inference

  @doc "Sets the dictation model or turns dictation off."
  defdelegate configure_dictation(model), to: Jidoka.Inference

  @doc "Returns dictation clip limits."
  defdelegate dictation_limits(), to: Jidoka.Inference

  @doc "Returns text from a temporary dictation clip."
  defdelegate transcribe_dictation(model, bytes, duration_ms), to: Jidoka.Inference

  @doc "Lists all capabilities known to the system."
  @spec capabilities() :: [map()]
  defdelegate capabilities(), to: Jidoka.Agents

  @doc "Returns public capability metadata for an exact reference or the latest version by ID."
  @spec capability(Jidoka.Agents.capability_reference()) :: {:ok, map()} | {:error, term()}
  defdelegate capability(reference), to: Jidoka.Agents

  @doc "Returns current readiness for one trusted capability."
  @spec capability_readiness(Jidoka.Agents.capability_reference()) ::
          {:ok, map()} | {:error, term()}
  defdelegate capability_readiness(reference), to: Jidoka.Agents

  @doc "Returns the Actions that product Agent definitions can select."
  @spec actions() :: [map()]
  defdelegate actions(), to: Jidoka.Agents

  @doc "Runs one Action against supplied in-memory state for workbench testing."
  @spec test_action(Jidoka.Agents.capability_reference(), map(), map()) ::
          {:ok, map()} | {:error, term()}
  defdelegate test_action(reference, input, state), to: Jidoka.Agents

  @doc "Returns Agent definition storage health."
  @spec system_health() :: map()
  defdelegate system_health(), to: Jidoka.System, as: :health

  @doc "Reads the cached application upgrade check status."
  defdelegate upgrade_status(), to: Jidoka.System

  @doc "Stores the system preference for automatic application upgrade checks."
  defdelegate set_automatic_upgrade_checks(enabled), to: Jidoka.System

  @doc "Requests one application upgrade check."
  defdelegate check_for_upgrade(), to: Jidoka.System

  @doc "Subscribes the caller to local upgrade status changes."
  defdelegate subscribe_to_upgrades(), to: Jidoka.System

  @doc "Creates one durable chat room for one human and one or more Agents."
  defdelegate create_chat_room(owner, agent_ids, attrs \\ %{}, opts \\ []),
    to: Jidoka.Chat,
    as: :create_room

  @doc "Creates a named group with typed participants."
  defdelegate create_chat_group(caller, participants, attrs \\ %{}),
    to: Jidoka.Chat,
    as: :create_group

  @doc "Opens the unique DM for the complete participant set."
  defdelegate open_chat_dm(caller, participants, attrs \\ %{}), to: Jidoka.Chat, as: :open_dm

  @doc "Opens the caller's main Chat with a saved Agent."
  def open_agent_chat(caller, agent_id) do
    with {:ok, _revision} <- get_agent_definition(agent_id),
         do: open_chat_dm(caller, [caller, {:agent, agent_id}])
  end

  @doc "Opens the caller's direct message with a permitted Agent."
  def start_chat_conversation(caller, agent_id, retry_key \\ nil) do
    with {:ok, _revision} <- get_agent_definition(agent_id) do
      Jidoka.Chat.start_conversation(caller, agent_id, retry_key)
    end
  end

  @doc "Saves a text prompt and returns the durable reply turn ID."
  defdelegate prompt_chat(caller, room_id, agent_id, text, retry_key),
    to: Jidoka.Chat,
    as: :prompt

  @doc "Reads the outcome of a turn in a direct message."
  defdelegate get_chat_turn(caller, room_id, agent_id, turn_id), to: Jidoka.Chat, as: :get_turn

  @doc "Reads status for Agent replies in an accessible thread."
  defdelegate chat_thread_reply_status(caller, room_id, root_id),
    to: Jidoka.Chat,
    as: :thread_reply_status

  @doc "Reads reply status in a private Operator room."
  defdelegate chat_operator_reply_status(caller, room_id),
    to: Jidoka.Chat,
    as: :operator_reply_status

  @doc "Reads reply status in the caller's private Agent Chat."
  defdelegate chat_private_reply_status(caller, room_id),
    to: Jidoka.Chat,
    as: :private_reply_status

  defdelegate subscribe_chat_turn(caller, room_id, agent_id, turn_id),
    to: Jidoka.Chat,
    as: :subscribe_turn

  defdelegate unsubscribe_chat_turn(turn_id), to: Jidoka.Chat, as: :unsubscribe_turn

  @doc "Cancels a queued or active turn in a direct message."
  defdelegate cancel_chat_turn(caller, room_id, agent_id, turn_id),
    to: Jidoka.Runtime,
    as: :cancel_chat_turn

  @doc "Lists rooms visible to the authenticated caller."
  defdelegate list_chat_rooms(caller, opts \\ []), to: Jidoka.Chat, as: :list_rooms

  @doc "Returns one chat room visible to the authenticated caller."
  defdelegate get_chat_room(owner, room_id), to: Jidoka.Chat, as: :get_room

  defdelegate update_chat_room(caller, room_id, revision, attrs),
    to: Jidoka.Chat,
    as: :update_room

  defdelegate join_chat_room(caller, room_id), to: Jidoka.Chat, as: :join_room
  defdelegate leave_chat_room(caller, room_id), to: Jidoka.Chat, as: :leave_room

  defdelegate add_chat_member(caller, room_id, participant, policy \\ nil),
    to: Jidoka.Chat,
    as: :add_member

  defdelegate remove_chat_member(caller, room_id, participant),
    to: Jidoka.Chat,
    as: :remove_member

  defdelegate subscribe_chat(caller, room_id), to: Jidoka.Chat, as: :subscribe
  defdelegate unsubscribe_chat(caller, room_id), to: Jidoka.Chat, as: :unsubscribe

  @doc "Subscribes the owner to live reply text in a private Operator room."
  defdelegate subscribe_chat_reply_progress(caller, room_id),
    to: Jidoka.Chat,
    as: :subscribe_reply_progress

  @doc "Unsubscribes the calling process from live reply text."
  defdelegate unsubscribe_chat_reply_progress(caller, room_id),
    to: Jidoka.Chat,
    as: :unsubscribe_reply_progress

  @doc "Reads saved Lua calls for a message in the caller's private Operator chat."
  def operator_lua_calls(caller, room_id, message_id) do
    with {:ok, {session_id, turn_id}} <-
           Jidoka.Chat.operator_reply_session(caller, room_id, message_id) do
      Jidoka.Runtime.lua_calls(session_id, turn_id)
    end
  end

  @doc false
  def operator_owner_room?(room_id) when is_binary(room_id) do
    match?({:ok, _owner}, operator_room_owner(room_id))
  end

  def operator_owner_room?(_room_id), do: false

  @doc "Previews and stores a proposed chat Agent in a private Operator room."
  def propose_agent_draft(room_id, fields) do
    with {:ok, owner} <- operator_room_owner(room_id),
         do: Jidoka.Agents.propose_chat(owner, room_id, fields)
  end

  @doc "Resolves a basic Agent by ID or name from the owner's private Operator Chat."
  def inspect_operator_agent(room, query) do
    with {:ok, _owner} <- operator_room_owner(room) do
      case Jidoka.Agents.resolve_chat_agent(query) do
        {:ok, %{agent: agent}} ->
          {:ok, %{agent: Map.put(agent, :live_revision, live_agent_revision(agent.id))}}

        result ->
          result
      end
    end
  end

  @doc "Stores a proposed edit to an exact Agent revision for the owner to approve."
  def propose_operator_revision(room, agent, base, fields, failed_run \\ nil) do
    with {:ok, owner} <- operator_room_owner(room),
         :ok <- validate_failed_operator_test(owner, room, agent, failed_run) do
      Jidoka.Agents.propose_chat_revision(owner, room, agent, base, fields, failed_run)
    end
  end

  @doc "Refreshes a pending proposal against the latest revision and requires a new review."
  def rebase_operator_revision(caller, room, draft, version) do
    with {:ok, owner} <- draft_owner(caller, room),
         do: Jidoka.Agents.rebase_chat_revision(owner, room, draft, version)
  end

  @doc "Starts an isolated test and records it in the owner's private Operator Chat."
  def start_operator_test(caller, room, agent, request) when is_map(request) do
    with {:ok, owner} <- draft_owner(caller, room),
         do: Jidoka.Runtime.start_test(owner, agent, Map.put(request, :room_id, room))
  end

  @doc "Lists test outcomes for this private Operator Chat."
  def list_operator_tests(caller, room, cursor \\ nil) do
    with {:ok, owner} <- draft_owner(caller, room),
         do: Jidoka.Runtime.list_chat_tests(owner, room, cursor)
  end

  @doc "Reads an isolated test saved in the owner's private Operator Chat."
  def get_operator_test(caller, room, run_id) do
    with {:ok, owner} <- draft_owner(caller, room),
         do: Jidoka.Runtime.get_chat_test(owner, room, run_id)
  end

  @doc "Lists the owner's Agent schedules and latest scheduled messages for the Operator."
  def operator_schedules(room) do
    with {:ok, owner} <- operator_room_owner(room),
         {:ok, rows} <- Jidoka.Runtime.agent_schedules(owner) do
      {:ok, Enum.map(rows, &Map.put(&1, :recent, schedule_messages(owner, &1)))}
    end
  end

  defp schedule_messages(owner, %{room_id: room, agent_id: agent, last_turn_id: turn})
       when is_binary(turn) do
    caller = {:human, owner}

    case get_chat_turn(caller, room, agent, turn) do
      {:ok, outcome} ->
        for id <- [outcome.message_id, get_in(outcome, [:reply, :id])],
            is_binary(id),
            {:ok, message} <- [read_chat_history(caller, room, {:message_view, id})] do
          %{
            "author" => message.author.id,
            "at" => to_string(message.timestamp),
            "text" => String.slice(message.text || "", 0, 300)
          }
        end

      _unavailable ->
        []
    end
  end

  defp schedule_messages(_owner, _row), do: []

  @doc "Starts an isolated test of a saved Agent from the Operator's current private Chat."
  def run_operator_test(room, agent, input, expectation \\ nil) do
    with {:ok, owner} <- operator_room_owner(room),
         {:ok, %{definition_version: revision}} <- Jidoka.Agents.get(agent) do
      Jidoka.Runtime.start_test(owner, agent, %{
        id: Jido.Id.uuid7(),
        revision: revision,
        input: input,
        expectation: expectation,
        room_id: room
      })
    end
  end

  @doc "Reads recent isolated test results for the Operator's current private Chat."
  def operator_test_results(room, run_id \\ nil) do
    with {:ok, owner} <- operator_room_owner(room) do
      if run_id,
        do: Jidoka.Runtime.get_chat_test(owner, room, run_id),
        else: Jidoka.Runtime.list_chat_tests(owner, room, nil)
    end
  end

  defp validate_failed_operator_test(_owner, _room, _agent, nil), do: :ok

  defp validate_failed_operator_test(owner, room, agent, run) do
    case Jidoka.Runtime.get_chat_test(owner, room, run) do
      {:ok, %{agent_id: ^agent, status: :failed}} -> :ok
      {:ok, _run} -> {:error, :test_run_not_retryable}
      {:error, _reason} = error -> error
    end
  end

  @doc "Lists the owner's saved drafts in this Operator room."
  def list_agent_drafts(caller, room_id) do
    with {:ok, owner} <- draft_owner(caller, room_id),
         do: Jidoka.Agents.list_chat_drafts(owner, room_id)
  end

  @doc "Edits a pending draft at its expected version."
  def edit_agent_draft(caller, room_id, draft_id, version, fields) do
    with {:ok, owner} <- draft_owner(caller, room_id),
         do: Jidoka.Agents.edit_chat_draft(owner, room_id, draft_id, version, fields)
  end

  @doc "Saves the exact Agent definition in the owner's approved draft."
  def approve_agent_draft(caller, room_id, draft_id, version) do
    with {:ok, owner} <- draft_owner(caller, room_id),
         do: Jidoka.Agents.approve_chat_draft(owner, room_id, draft_id, version)
  end

  defp draft_owner(caller, room) do
    with {:ok, owner} <- current_owner(caller),
         {:ok, ^owner} <- operator_room_owner(room) do
      {:ok, owner}
    else
      _unavailable -> {:error, :forbidden}
    end
  end

  defp current_owner(%Jidoka.Accounts.User{id: id, node_owner: true}) do
    case Jidoka.Accounts.owner() do
      {:ok, %{id: ^id}} -> {:ok, id}
      _unavailable -> {:error, :forbidden}
    end
  end

  defp current_owner(_caller), do: {:error, :forbidden}

  defp operator_room_owner(room_id) when is_binary(room_id) do
    with {:ok, %{id: owner}} <- Jidoka.Accounts.owner(),
         {:ok, %{kind: :dm, owner: {:human, ^owner}, agents: [%{agent_id: "operator"}]}} <-
           Jidoka.Chat.get_room({:human, owner}, room_id) do
      {:ok, owner}
    else
      _unavailable -> {:error, :forbidden}
    end
  end

  defp operator_room_owner(_room_id), do: {:error, :forbidden}

  @doc "Returns the ordered shared transcript visible to the caller."
  defdelegate list_chat_messages(owner, room_id, opts \\ []),
    to: Jidoka.Chat,
    as: :list_messages

  @doc "Returns the file count and byte limits for one Chat post."
  defdelegate chat_attachment_limits(), to: Jidoka.Chat, as: :attachment_limits

  @doc """
  Reads Chat history for a room owner or a trusted Agent identity.

  Queries include `{:context, trigger_id}`, `{:message, id}`, `{:window, id, opts}`,
  `{:thread, root_id, opts}`, `{:threads, opts}`, `{:timeline, opts}`, and
  `{:activity, kind, opts}`. Activity kinds are `:authored`, `:replies`, and `:mentions`.
  Page options accept `:limit` and a returned cursor as `:before` or `:after`.
  The `{:room, opts}` query includes replies in every thread and returns a resume cursor.
  Activity queries also accept `:thread_id`. Use a cursor with the query that returned it.
  Context queries return at most 20 history excerpts with up to 4,000 bytes of history text.
  Search uses `{:search, terms, opts}` with optional thread, author, time, and cursor filters.
  Use `{:message_view, id}` for the full message text and attachment details.
  Use `{:attachment, message_id, attachment_id}` to read the bytes of an attachment.
  """
  defdelegate read_chat_history(principal, room_id, query), to: Jidoka.Chat, as: :read_history

  @doc "Searches saved Agent Turn entries in an authorized room."
  defdelegate search_turn_history(principal, room_id, input), to: Jidoka.Chat

  @doc "Reads saved Agent Turn entries in Session order in an authorized room."
  defdelegate read_turn_history(principal, room_id, input), to: Jidoka.Chat

  defdelegate chat_summary_batch(caller, room_id, thread_id \\ nil),
    to: Jidoka.Chat,
    as: :summary_batch

  defdelegate save_chat_summary(caller, room_id, thread_id, revision, source_ids, text),
    to: Jidoka.Chat,
    as: :save_summary

  @doc "Commits a message under the authenticated human or executing Agent identity."
  defdelegate post_chat_message(owner, room_id, post, opts \\ []),
    to: Jidoka.Chat,
    as: :post_message

  @doc "Posts a response to a Chat card in the authenticated participant's name."
  defdelegate respond_to_chat_card(caller, room_id, message_id, option_id),
    to: Jidoka.Chat,
    as: :respond_to_interaction
end
