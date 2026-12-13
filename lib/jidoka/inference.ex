defmodule Jidoka.Inference do
  use Boundary,
    deps: [Jidoka.{Repo, Settings, Storage, Vault}],
    exports: [Assessment, Client, Usage.StreamTracker]

  @moduledoc """
  Manages model selection, connections, provider credentials, and inference usage.
  """

  alias Jidoka.Inference.{
    Assessment,
    Assessor,
    Catalog,
    Configuration,
    Credentials,
    Dictation,
    Probe,
    Scanner,
    Usage
  }

  alias Jidoka.Inference.Credentials.Accounts

  @doc false
  defdelegate connections(), to: Accounts, as: :list
  @doc false
  defdelegate create_connection(attrs), to: Accounts, as: :create
  @doc false
  defdelegate rotate_connection(id, key), to: Accounts, as: :rotate
  @doc false
  defdelegate revoke_connection(id), to: Accounts, as: :revoke
  @doc false
  defdelegate selection(agent, id), to: Accounts

  @type probe_error :: :incompatible_model | :timeout | :rate_limited | :unavailable
  @text_request_observer {__MODULE__, :text_request_observer}

  @doc false
  defdelegate bind_context(agent, version, context, selected \\ nil),
    to: Jidoka.Inference.Connection

  @doc false
  def observe_text_requests(observer) when is_function(observer, 3) do
    Process.put(@text_request_observer, observer)
  end

  def observe_text_requests(nil), do: Process.delete(@text_request_observer)

  @doc false
  def notify_text_request(model, messages, opts) do
    if observer = Process.get(@text_request_observer), do: observer.(model, messages, opts)
  end

  @doc "Lists catalog models available through configured ReqLLM providers."
  defdelegate available_models(), to: Catalog

  @doc "Returns the canonical provider-qualified model reference."
  defdelegate canonical_model(model), to: Configuration

  @doc "Saves a model alias in Settings."
  defdelegate configure_model(name, model, opts \\ []), to: Configuration, as: :put

  @doc "Lists the effective model aliases."
  defdelegate list_model_aliases(opts \\ []), to: Configuration, as: :list

  @doc "Deletes a model alias from the requested Settings scope."
  defdelegate delete_model_alias(name, opts \\ []), to: Configuration, as: :delete

  @doc "Checks that a model can answer a short request."
  @spec verify(String.t(), keyword()) :: :ok | {:error, probe_error()}
  defdelegate verify(model, opts \\ []), to: Probe

  @doc """
  Scans connections and returns local servers, findings, models, and a recommendation.

  Set `:mode` to `:local` to check only the local server inventory.
  Set `:refresh?` to `false` to skip live detection.
  Set `:model_filter` to limit model choices and recommendations for a specific use.
  """
  @spec scan(keyword()) :: Assessment.t()
  def scan(opts \\ []) do
    mode = Keyword.get(opts, :mode, :connections)

    detected =
      if Keyword.get(opts, :refresh?, true) do
        Keyword.get_lazy(opts, :scan, fn -> scanner().scan(mode) end)
      else
        %{harnesses: [], local_llms: []}
      end

    case mode do
      :connections -> Assessor.assess(detected, opts)
      :local -> %Assessment{local_servers: Scanner.inventory(detected.local_llms)}
    end
  end

  @doc "Lists provider credential status and display information."
  defdelegate provider_statuses(), to: Credentials, as: :statuses

  @doc "Saves a key or token for a provider identified by a string."
  defdelegate put_provider_credential(provider_id, api_key), to: Credentials, as: :put

  @doc "Deletes the saved key or token for a provider identified by a string."
  defdelegate delete_provider_credential(provider_id), to: Credentials, as: :delete

  @doc "Copies provider keys from the environment into encrypted storage."
  defdelegate import_environment_credentials(), to: Credentials, as: :import_environment

  @doc "Lists configured models that can transcribe a Chat recording."
  defdelegate dictation_options(), to: Dictation, as: :options

  @doc "Returns the active dictation model and provider."
  defdelegate dictation_model(), to: Dictation, as: :current

  @doc "Sets the dictation model or turns dictation off."
  defdelegate configure_dictation(model), to: Dictation, as: :configure

  @doc "Returns the size and duration limits for one dictation clip."
  defdelegate dictation_limits(), to: Dictation, as: :limits

  @doc "Returns text from a temporary dictation clip."
  defdelegate transcribe_dictation(model, bytes, duration_ms), to: Dictation, as: :transcribe

  @doc "Returns the most recent inference usage records. The limit must be 1 to 250."
  @spec list_usage(pos_integer()) ::
          {:ok, [map()]} | {:error, :invalid_limit | :usage_storage_error}
  defdelegate list_usage(limit \\ 50), to: Usage, as: :list

  @doc "Aggregates recorded inference usage for a time window."
  defdelegate usage_trends(since, until), to: Usage, as: :trends

  @doc false
  defdelegate sync_credentials(), to: Credentials, as: :sync

  defp scanner, do: Application.get_env(:jidoka, :inference_scanner, Scanner)
end
