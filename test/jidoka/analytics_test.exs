defmodule Jidoka.AnalyticsTest do
  use ExUnit.Case, async: false

  alias Jidoka.Analytics
  alias Jidoka.Analytics.Reporters.Telemetry

  setup do
    original_config = Application.get_env(:jidoka, Analytics)

    root =
      Path.join(System.tmp_dir!(), "jidoka-analytics-#{System.unique_integer([:positive])}")

    config = [
      consent: :denied,
      reporter: Telemetry,
      installation_identity_path: Path.join(root, "installation_id")
    ]

    Application.put_env(:jidoka, Analytics, config)

    on_exit(fn ->
      File.rm_rf(root)

      if is_nil(original_config) do
        Application.delete_env(:jidoka, Analytics)
      else
        Application.put_env(:jidoka, Analytics, original_config)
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
      actor_definition: %{},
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
      Analytics,
      Keyword.put(analytics_config(), :reporter, Jidoka.FailingAnalyticsReporter)
    )

    assert {:error, :reporter_failed} =
             Analytics.emit(:actor_created, %{source: :onboarding, enabled?: true})

    assert_received {:telemetry_event, %{count: 1}, %{event_name: :actor_created} = metadata}
    refute Map.has_key?(metadata, :error)
    refute Map.has_key?(metadata, :reason)
  end

  defp grant_consent do
    Application.put_env(
      :jidoka,
      Analytics,
      Keyword.put(analytics_config(), :consent, :granted)
    )
  end

  defp analytics_config, do: Application.fetch_env!(:jidoka, Analytics)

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
