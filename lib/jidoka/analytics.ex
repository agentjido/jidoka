defmodule Jidoka.Analytics do
  use Boundary, deps: [Jidoka.Settings]

  @moduledoc """
  Reports consented, schema-controlled product events.

  The default reporter sends validated events only to the local `:telemetry`
  bus. It does not make a network request.
  """

  alias Jidoka.Analytics.{Config, Event, InstallationIdentity, Schema}
  alias Jidoka.Analytics.Reporters.Telemetry
  alias Jidoka.Settings

  @reporter_error_event [:jidoka, :analytics, :reporter, :error]
  @consent_key "privacy.analytics.enabled"

  @type emit_result :: {:ok, :reported | :consent_denied} | {:error, term()}

  @doc "Returns the product event names that this build accepts."
  @spec events() :: [atom()]
  def events, do: Schema.events()

  @doc "Returns the schema for one product event."
  @spec schema(atom()) :: {:ok, map()} | {:error, :unknown_event}
  def schema(name), do: Schema.fetch(name)

  @doc "Returns true only when anonymous product analytics consent is explicit."
  @spec consent?() :: boolean()
  def consent? do
    match?({:ok, true}, Settings.resolve(@consent_key, default: Config.consent_default?()))
  end

  @doc "Returns the stable anonymous identity for this installation."
  @spec installation_id() ::
          {:ok, String.t()} | {:error, :installation_identity_unavailable}
  def installation_id do
    with {:ok, path} <- Config.installation_identity_path() do
      InstallationIdentity.fetch(path)
    end
  end

  @doc "Validates and reports one product event when consent is present."
  @spec emit(atom(), map()) :: emit_result()
  def emit(name, properties \\ %{}) do
    with {:ok, schema_version, properties} <- Schema.validate(name, properties) do
      if consent?() do
        report(name, schema_version, properties)
      else
        {:ok, :consent_denied}
      end
    end
  end

  defp report(name, schema_version, properties) do
    with {:ok, installation_id} <- installation_id() do
      event = %Event{
        name: name,
        schema_version: schema_version,
        installation_id: installation_id,
        occurred_at: DateTime.utc_now() |> DateTime.truncate(:millisecond),
        properties: properties
      }

      call_reporter(event)
    end
  end

  defp call_reporter(event) do
    reporter = Config.reporter(Telemetry)

    if Code.ensure_loaded?(reporter) and function_exported?(reporter, :report, 1) do
      case reporter.report(event) do
        :ok -> {:ok, :reported}
        _error -> reporter_failed(event.name)
      end
    else
      reporter_failed(event.name)
    end
  rescue
    _exception -> reporter_failed(event.name)
  catch
    _kind, _reason -> reporter_failed(event.name)
  end

  defp reporter_failed(event_name) do
    :telemetry.execute(@reporter_error_event, %{count: 1}, %{event_name: event_name})
    {:error, :reporter_failed}
  end
end
