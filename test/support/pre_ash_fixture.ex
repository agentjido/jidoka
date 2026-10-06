defmodule JidokaTest.PreAshFixture do
  @moduledoc false

  import Ecto.Changeset
  import Ecto.Query

  alias JidokaTest.PreAshFixture.{Agent, AgentEvent}

  defmodule Agent do
    @moduledoc false

    use Ecto.Schema

    import Ecto.Changeset

    @primary_key {:id, :string, autogenerate: false}
    schema "jidoka_agents" do
      field :name, :string
      field :description, :string, default: ""
      field :definition, :map
      field :initial_state, :map, default: %{}
      field :enabled, :boolean, default: false
      field :activation, Ecto.Enum, values: [:eager, :lazy], default: :lazy
      field :version, :integer, default: 1

      timestamps(type: :utc_datetime_usec)
    end

    def create_changeset(attrs) do
      %__MODULE__{}
      |> cast(attrs, [
        :id,
        :name,
        :description,
        :definition,
        :initial_state,
        :enabled,
        :activation,
        :version
      ])
      |> validate_required([
        :id,
        :name,
        :definition,
        :initial_state,
        :enabled,
        :activation,
        :version
      ])
      |> unique_constraint(:id)
    end

    def start_changeset(agent) do
      agent
      |> change(enabled: true, version: agent.version + 1)
      |> validate_number(:version, greater_than: 1)
    end
  end

  defmodule AgentEvent do
    @moduledoc false

    use Ecto.Schema

    import Ecto.Changeset

    @required_fields ~w(subject_type subject_id subject_version event_type event_version data)a

    schema "jidoka_agent_events" do
      field :subject_type, :string
      field :subject_id, :string
      field :subject_version, :integer
      field :event_type, :string
      field :event_version, :integer, default: 1
      field :data, :map
      field :metadata, :map, default: %{}

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    def changeset(attrs) do
      %__MODULE__{}
      |> cast(attrs, @required_fields ++ [:metadata])
      |> validate_required(@required_fields ++ [:metadata])
      |> validate_number(:subject_version, greater_than: 0)
      |> validate_number(:event_version, greater_than: 0)
      |> unique_constraint(:subject_version,
        name: :jidoka_agent_events_subject_version_index
      )
    end
  end

  def seed!(repo) do
    timestamp = ~U[2026-09-30 12:34:56.123456Z]
    eager_document = document("legacy-eager", "Ågent 東京", %{"count" => 7})
    lazy_document = document("legacy-lazy", "Legacy Lazy", %{})

    {:ok, fixture} =
      repo.transaction(fn ->
        eager =
          repo.insert!(%Agent{
            id: eager_document["id"],
            name: eager_document["name"],
            description: eager_document["description"],
            definition: stored_definition(eager_document),
            initial_state: eager_document["initial_state"],
            enabled: true,
            activation: :eager,
            version: 2,
            inserted_at: timestamp,
            updated_at: timestamp
          })

        lazy =
          repo.insert!(%Agent{
            id: lazy_document["id"],
            name: lazy_document["name"],
            description: lazy_document["description"],
            definition: stored_definition(lazy_document),
            initial_state: lazy_document["initial_state"],
            enabled: false,
            activation: :lazy,
            version: 1,
            inserted_at: timestamp,
            updated_at: timestamp
          })

        insert_event!(repo, eager_document, 1, "agent.created", timestamp, %{
          "enabled" => false,
          "activation" => "eager"
        })

        insert_event!(repo, eager_document, 2, "agent.started", timestamp, %{
          "enabled" => true
        })

        insert_event!(repo, lazy_document, 1, "agent.created", timestamp, %{
          "enabled" => false,
          "activation" => "lazy"
        })

        %{eager: eager, lazy: lazy, timestamp: timestamp}
      end)

    fixture
  end

  def start_agent!(repo, id) do
    agent = repo.get!(Agent, id)
    started = repo.update!(Agent.start_changeset(agent))

    event =
      AgentEvent.changeset(%{
        subject_type: "agent",
        subject_id: id,
        subject_version: started.version,
        event_type: "agent.started",
        event_version: 1,
        data: %{"enabled" => true},
        metadata: %{"writer" => "pre-ash"}
      })

    {started, repo.insert!(event)}
  end

  def append_event!(repo, id, subject_version, event_type, data) do
    repo.insert!(
      AgentEvent.changeset(%{
        subject_type: "agent",
        subject_id: id,
        subject_version: subject_version,
        event_type: event_type,
        event_version: 1,
        data: data,
        metadata: %{"writer" => "pre-ash"}
      })
    )
  end

  def list_agents(repo), do: repo.all(from(agent in Agent, order_by: agent.id))

  def document(id, name, initial_state) do
    %{
      "id" => id,
      "name" => name,
      "description" => "Pré-Ash fixture 👋",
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
      if event_type == "agent.created" do
        Map.merge(extra_data, %{"definition" => document})
      else
        extra_data
      end

    repo.insert!(%AgentEvent{
      subject_type: "agent",
      subject_id: document["id"],
      subject_version: subject_version,
      event_type: event_type,
      event_version: 1,
      data: data,
      metadata: %{"writer" => "pre-ash", "empty" => %{}},
      inserted_at: timestamp
    })
  end
end

defmodule JidokaTest.SqliteLifecycleRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :jidoka,
    adapter: Ecto.Adapters.SQLite3
end
