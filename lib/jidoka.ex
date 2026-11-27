defmodule Jidoka do
  use Boundary,
    deps: [],
    exports: [
      Accounts,
      Accounts.Scope,
      Accounts.Token,
      Accounts.User,
      Agents,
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

  @doc "Starts a saved Agent revision and waits for Runtime readiness."
  defdelegate activate_agent(id, opts), to: Jidoka.Runtime

  @doc "Reads the Agent's saved revision and current Runtime residency."
  defdelegate agent_runtime_status(id), to: Jidoka.Runtime, as: :agent_status

  @doc "Reads the current stored revision of an Agent definition."
  @spec get_agent_definition(String.t()) :: {:ok, Jidoka.Agents.revision()} | {:error, term()}
  defdelegate get_agent_definition(id), to: Jidoka.Agents, as: :get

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

  @doc "Saves the built-in Operator's model and reasoning effort."
  defdelegate configure_operator_model(model, effort), to: Jidoka.Agents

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

  @doc "Starts a fresh private conversation with a permitted Agent."
  def start_chat_conversation(caller, agent_id, retry_key \\ nil) do
    with {:ok, _revision} <- get_agent_definition(agent_id) do
      Jidoka.Chat.start_conversation(caller, agent_id, retry_key)
    end
  end

  @doc "Saves a text prompt and returns the durable reply turn ID."
  defdelegate prompt_chat(caller, room_id, agent_id, text, retry_key),
    to: Jidoka.Chat,
    as: :prompt

  @doc "Reads the outcome of a turn in a private conversation."
  defdelegate get_chat_turn(caller, room_id, agent_id, turn_id), to: Jidoka.Chat, as: :get_turn

  @doc "Reads status for Agent replies in an accessible thread."
  defdelegate chat_thread_reply_status(caller, room_id, root_id),
    to: Jidoka.Chat,
    as: :thread_reply_status

  @doc "Reads reply status in a private Operator room."
  defdelegate chat_operator_reply_status(caller, room_id),
    to: Jidoka.Chat,
    as: :operator_reply_status

  defdelegate subscribe_chat_turn(caller, room_id, agent_id, turn_id),
    to: Jidoka.Chat,
    as: :subscribe_turn

  defdelegate unsubscribe_chat_turn(turn_id), to: Jidoka.Chat, as: :unsubscribe_turn

  @doc "Cancels a queued or active turn in a private conversation."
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
    with {:ok, %{id: owner}} <- Jidoka.Accounts.owner(),
         {:ok, %{kind: :dm, owner: {:human, ^owner}, agents: [%{agent_id: "operator"}]}} <-
           Jidoka.Chat.get_room({:human, owner}, room_id) do
      true
    else
      _unavailable -> false
    end
  end

  def operator_owner_room?(_room_id), do: false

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
