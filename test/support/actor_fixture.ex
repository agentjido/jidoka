defmodule JidokaTest.ActorFixture do
  @moduledoc false

  import Ecto.Query

  alias JidokaTest.ActorFixture.{Actor, ActorEvent}

  def seed!(repo) do
    timestamp = ~U[2026-09-30 12:34:56.123456Z]
    eager_document = document("fixture-eager", "Actor 東京", %{"count" => 7})
    lazy_document = document("fixture-lazy", "Fixture Lazy", %{})

    {:ok, fixture} =
      repo.transaction(fn ->
        eager =
          repo.insert!(%Actor{
            id: eager_document["id"],
            name: eager_document["name"],
            description: eager_document["description"],
            definition: stored_definition(eager_document),
            initial_state: eager_document["initial_state"],
            enabled: true,
            activation: :eager,
            stream_version: 2,
            definition_version: 1,
            definition_status: :ready,
            inserted_at: timestamp,
            updated_at: timestamp
          })

        lazy =
          repo.insert!(%Actor{
            id: lazy_document["id"],
            name: lazy_document["name"],
            description: lazy_document["description"],
            definition: stored_definition(lazy_document),
            initial_state: lazy_document["initial_state"],
            enabled: false,
            activation: :lazy,
            stream_version: 1,
            definition_version: 1,
            definition_status: :ready,
            inserted_at: timestamp,
            updated_at: timestamp
          })

        insert_event!(repo, eager_document, 1, "actor.created", timestamp, %{
          "enabled" => false,
          "activation" => "eager"
        })

        insert_event!(repo, eager_document, 2, "actor.enabled", timestamp, %{
          "enabled" => true
        })

        insert_event!(repo, lazy_document, 1, "actor.created", timestamp, %{
          "enabled" => false,
          "activation" => "lazy"
        })

        %{eager: eager, lazy: lazy, timestamp: timestamp}
      end)

    fixture
  end

  def enable_actor!(repo, id) do
    actor = repo.get!(Actor, id)
    enabled = repo.update!(Actor.enable_changeset(actor))

    event =
      ActorEvent.changeset(%{
        subject_type: "actor",
        subject_id: id,
        subject_version: enabled.stream_version,
        event_type: "actor.enabled",
        event_version: 1,
        data: %{"enabled" => true},
        metadata: %{"writer" => "actor-fixture"}
      })

    {enabled, repo.insert!(event)}
  end

  def append_event!(repo, id, subject_version, event_type, data) do
    repo.insert!(
      ActorEvent.changeset(%{
        subject_type: "actor",
        subject_id: id,
        subject_version: subject_version,
        event_type: event_type,
        event_version: 1,
        data: data,
        metadata: %{"writer" => "actor-fixture"}
      })
    )
  end

  def list_actors(repo), do: repo.all(from(actor in Actor, order_by: actor.id))

  def document(id, name, initial_state) do
    %{
      "id" => id,
      "name" => name,
      "description" => "Actor fixture 👋",
      "initial_state" => initial_state,
      "schema" => %{"type" => "object"},
      "routes" => [],
      "fixture" => %{
        "empty" => %{},
        "nested" => [%{"unicode" => "東京"}, %{"null" => nil}]
      }
    }
  end

  defp stored_definition(document) do
    Map.drop(document, ["id", "name", "description", "initial_state"])
  end

  defp insert_event!(repo, document, subject_version, event_type, timestamp, extra_data) do
    data =
      if event_type == "actor.created" do
        Map.merge(extra_data, %{
          "definition" => document,
          "definition_version" => 1,
          "definition_status" => "ready"
        })
      else
        extra_data
      end

    repo.insert!(%ActorEvent{
      subject_type: "actor",
      subject_id: document["id"],
      subject_version: subject_version,
      event_type: event_type,
      event_version: 1,
      data: data,
      metadata: %{"writer" => "actor-fixture", "empty" => %{}},
      inserted_at: timestamp
    })
  end
end
