defmodule Jidoka.AnalyticsTest do
  use Jidoka.StorageCase, async: false

  alias Jidoka.Analytics
  alias Jidoka.Analytics.Config
  alias Jidoka.Analytics.Reporters.Telemetry
  alias Jidoka.Settings

  setup do
    original_config = Application.get_env(:jidoka, :analytics)

    root =
      Path.join(System.tmp_dir!(), "jidoka-analytics-#{System.unique_integer([:positive])}")

    config = [
      consent: :denied,
      reporter: Telemetry,
      installation_identity_path: Path.join(root, "installation_id")
    ]

    Application.put_env(:jidoka, :analytics, config)

    on_exit(fn ->
      File.rm_rf(root)

      if is_nil(original_config) do
        Application.delete_env(:jidoka, :analytics)
      else
        Application.put_env(:jidoka, :analytics, original_config)
      end
    end)

    :ok
  end

  test "does not create an identity or report an event without consent" do
    attach_handler([:jidoka, :analytics, :product_event])

    assert {:ok, :consent_denied} =
             Analytics.emit(:application_started, %{target: :desktop, app_version: "0.1.0"})

    refute_received {:telemetry_event, _measurements, _metadata}
    refute File.exists?(analytics_config()[:installation_identity_path])
  end

  test "reports a validated event with an anonymous installation identity" do
    grant_consent()
    attach_handler([:jidoka, :analytics, :product_event])

    assert {:ok, :reported} =
             Analytics.emit(:onboarding_completed, %{
               connection_source: :local,
               owner_registered?: true,
               elapsed_ms: 42
             })

    assert_received {:telemetry_event, %{count: 1}, metadata}
    assert metadata.event_name == :onboarding_completed
    assert metadata.schema_version == 1
    installation_id = metadata.installation_id
    assert {:ok, ^installation_id} = Ecto.UUID.cast(installation_id)

    assert metadata.properties == %{
             connection_source: :local,
             owner_registered?: true,
             elapsed_ms: 42
           }

    assert is_integer(metadata.occurred_at_unix_ms)
  end

  test "rejects data fields that can contain protected product content" do
    protected_properties = [
      prompt: "private prompt",
      response: "private response",
      api_key: "private key",
      email: "person@example.test",
      agent_definition: %{},
      file_path: "/private/file",
      error: RuntimeError.exception("private error")
    ]

    for {property, value} <- protected_properties do
      assert {:error, :prohibited_properties} =
               Analytics.emit(:application_started, %{property => value, target: :desktop})
    end
  end

  test "accepts only known events, properties, and property types" do
    assert {:error, :unknown_event} = Analytics.emit(:unknown_event, %{})

    assert {:error, :unknown_properties} =
             Analytics.emit(:application_started, %{target: :desktop, free_text: "text"})

    assert {:error, {:missing_properties, [:target]}} =
             Analytics.emit(:application_started, %{app_version: "0.1.0"})

    assert {:error, {:invalid_property, :target}} =
             Analytics.emit(:application_started, %{target: :other})

    assert {:error, {:invalid_property, :app_version}} =
             Analytics.emit(:application_started, %{
               target: :desktop,
               app_version: "person@example.test"
             })
  end

  test "does not return a raw reporter error" do
    grant_consent()
    attach_handler([:jidoka, :analytics, :reporter, :error])

    Application.put_env(
      :jidoka,
      :analytics,
      Keyword.put(analytics_config(), :reporter, Jidoka.FailingAnalyticsReporter)
    )

    assert {:error, :reporter_failed} =
             Analytics.emit(:agent_created, %{source: :onboarding, enabled?: true})

    assert_received {:telemetry_event, %{count: 1}, %{event_name: :agent_created} = metadata}
    refute Map.has_key?(metadata, :error)
    refute Map.has_key?(metadata, :reason)
  end

  test "publishes the closed event catalog and schema API" do
    assert Analytics.events() == [
             :agent_created,
             :ai_request_completed,
             :application_started,
             :onboarding_completed
           ]

    assert {:ok, %{version: 1}} = Analytics.schema(:application_started)
    assert {:error, :unknown_event} = Analytics.schema("application_started")
    assert {:error, {:missing_properties, [:target]}} = Analytics.emit(:application_started)
  end

  test "validates non-map properties and non-binary semantic versions" do
    assert {:error, :invalid_properties} =
             Jidoka.Analytics.Schema.validate(:application_started, :invalid)

    assert {:error, :unknown_event} =
             Jidoka.Analytics.Schema.validate(:unknown, :invalid)

    assert {:error, {:invalid_property, :app_version}} =
             Analytics.emit(:application_started, %{target: :desktop, app_version: 1})

    assert {:error, :prohibited_properties} =
             Analytics.emit(:application_started, %{"raw-error" => "hidden", target: :desktop})

    assert {:error, :unknown_properties} =
             Analytics.emit(:application_started, %{123 => true, target: :desktop})
  end

  test "contains missing, raising, and throwing reporter implementations" do
    grant_consent()

    for reporter <- [
          JidokaTest.MissingAnalyticsReporter,
          JidokaTest.RaisingAnalyticsReporter,
          JidokaTest.ThrowingAnalyticsReporter
        ] do
      Application.put_env(
        :jidoka,
        :analytics,
        Keyword.put(analytics_config(), :reporter, reporter)
      )

      assert {:error, :reporter_failed} =
               Analytics.emit(:agent_created, %{source: :api, enabled?: false})
    end
  end

  test "uses the data root fallback for an invalid analytics configuration" do
    original_data_root = Application.get_env(:jidoka, :data_root)
    data_root = Path.join(System.tmp_dir!(), "jidoka-analytics-config")

    on_exit(fn ->
      if is_nil(original_data_root),
        do: Application.delete_env(:jidoka, :data_root),
        else: Application.put_env(:jidoka, :data_root, original_data_root)
    end)

    Application.put_env(:jidoka, :analytics, :invalid)
    Application.put_env(:jidoka, :data_root, data_root)

    assert Config.reporter(:default_reporter) == :default_reporter
    refute Config.consent_default?()

    expected_path = Path.join([data_root, "analytics", "installation_id"])
    assert {:ok, ^expected_path} = Config.installation_identity_path()

    Application.delete_env(:jidoka, :data_root)
    assert {:error, :installation_identity_unavailable} = Config.installation_identity_path()
  end

  defp grant_consent do
    assert :ok = Settings.put("privacy.analytics.enabled", true)
  end

  defp analytics_config, do: Application.fetch_env!(:jidoka, :analytics)

  defp attach_handler(event_name) do
    test_process = self()
    handler_id = {__MODULE__, event_name, System.unique_integer([:positive])}

    :ok =
      :telemetry.attach(
        handler_id,
        event_name,
        &__MODULE__.handle_telemetry/4,
        test_process
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  @doc false
  def handle_telemetry(_event_name, measurements, metadata, test_process) do
    send(test_process, {:telemetry_event, measurements, metadata})
  end
end

defmodule JidokaTest.RaisingAnalyticsReporter do
  @moduledoc false
  def report(_event), do: raise("contained reporter failure")
end

defmodule JidokaTest.ThrowingAnalyticsReporter do
  @moduledoc false
  def report(_event), do: throw(:contained_reporter_failure)
end
