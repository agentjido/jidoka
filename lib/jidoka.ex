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
      Onboarding,
      Onboarding.Access,
      Onboarding.GuideAgent,
      Onboarding.ScanResult,
      Onboarding.Snapshot,
      Release,
      Repo.Postgres,
      Repo.Sqlite,
      Runtime,
      Settings,
      Startup,
      Storage,
      Storage.Resource,
      System,
      Vault,
      Workspaces,
      Workspaces.Handle
    ]

  @moduledoc """
  The transport-neutral public API for Jidoka.
  """

  @doc "Stores the first revision of an Agent definition."
  @spec create_agent(map()) :: {:ok, Jidoka.Agents.revision()} | {:error, term()}
  defdelegate create_agent(document), to: Jidoka.Agents, as: :create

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

  @doc "Activates a managed instance for a saved Agent definition."
  defdelegate activate_agent(agent_id, opts \\ []), to: Jidoka.Runtime

  @doc "Reads the applied definition version and residency."
  defdelegate get_agent_instance(agent_id), to: Jidoka.Runtime

  @doc "Stops a live activation and keeps its checkpoint."
  defdelegate hibernate_agent(agent_id), to: Jidoka.Runtime

  @doc "Applies an exact saved revision to an idle instance."
  defdelegate apply_agent_revision(agent_id, version, opts), to: Jidoka.Runtime

  @doc false
  defdelegate authenticate_inbox(agent_id, token), to: Jidoka.Runtime

  @doc "Stores one complete Signal in an Agent Inbox."
  @spec put_inbox_signal(String.t(), Jido.Signal.t() | map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  defdelegate put_inbox_signal(agent_id, signal, opts \\ []),
    to: Jidoka.Runtime

  @doc "Returns one Agent Inbox."
  @spec get_inbox(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_inbox(agent_id), to: Jidoka.Runtime

  @doc "Lists recent items for one Agent Inbox."
  @spec list_inbox_items(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_inbox_items(agent_id, opts \\ []),
    to: Jidoka.Runtime

  @doc "Returns one Inbox item with its complete Signal envelope."
  @spec get_inbox_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_inbox_item(item_id), to: Jidoka.Runtime

  @doc "Pauses consumption for one Agent Inbox."
  @spec pause_inbox(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate pause_inbox(agent_id), to: Jidoka.Runtime

  @doc "Resumes consumption for one Agent Inbox."
  @spec resume_inbox(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate resume_inbox(agent_id), to: Jidoka.Runtime

  @doc "Queues a failed Inbox item again when Runtime can prove it did not enter Jido."
  @spec retry_inbox_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate retry_inbox_item(item_id), to: Jidoka.Runtime

  @doc "Discards an Inbox item that Runtime can prove did not enter Jido."
  @spec discard_inbox_item(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate discard_inbox_item(item_id), to: Jidoka.Runtime

  @doc "Rotates the bearer token for external Agent Inbox ingress."
  @spec rotate_inbox_token(String.t()) ::
          {:ok, %{token: String.t(), token_prefix: String.t()}} | {:error, term()}
  defdelegate rotate_inbox_token(agent_id), to: Jidoka.Runtime

  @doc "Creates one durable AI Session for an Agent."
  @spec create_session(String.t(), map() | keyword()) :: {:ok, map()} | {:error, term()}
  defdelegate create_session(agent_id, attrs \\ %{}), to: Jidoka.Runtime

  @doc "Lists one bounded page of an Agent's durable AI Sessions."
  @spec list_sessions(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_sessions(agent_id, opts \\ []), to: Jidoka.Runtime

  @doc "Lists one bounded page of durable AI Session summaries without Messages."
  @spec list_session_summaries(String.t(), keyword()) :: {:ok, [map()]} | {:error, term()}
  defdelegate list_session_summaries(agent_id, opts \\ []),
    to: Jidoka.Runtime

  @doc "Returns one durable AI Session and its ordered Messages."
  @spec get_session(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate get_session(session_id), to: Jidoka.Runtime

  @doc "Closes one durable AI Session."
  @spec close_session(String.t()) :: {:ok, map()} | {:error, term()}
  defdelegate close_session(session_id), to: Jidoka.Runtime

  @doc "Sends one Message through a selected durable AI Session."
  @spec send_message(String.t(), String.t(), keyword()) :: term() | {:error, term()}
  defdelegate send_message(session_id, input, opts \\ []), to: Jidoka.Runtime

  @doc "Creates one durable chat room for one human and one or more Agents."
  defdelegate create_chat_room(owner, agent_ids, attrs \\ %{}, opts \\ []),
    to: Jidoka.Chat,
    as: :create_room

  @doc "Returns one owned chat room."
  defdelegate get_chat_room(owner, room_id), to: Jidoka.Chat, as: :get_room

  @doc "Returns the ordered shared transcript for one owned chat room."
  defdelegate list_chat_messages(owner, room_id, opts \\ []),
    to: Jidoka.Chat,
    as: :list_messages

  @doc "Posts one human message and runs the selected room Agents."
  defdelegate post_chat_message(owner, room_id, post, opts \\ []),
    to: Jidoka.Chat,
    as: :post_message
end
