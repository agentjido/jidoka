defmodule JidokaTest.Job do
  @moduledoc false
  use Jidoka.Storage.Resource, domain: JidokaTest.Jobs
  alias Jidoka.Repo.Sqlite

  postgres do
    table "fixture_jobs"
    migrate? false
  end

  sqlite do
    table "fixture_jobs"
    repo &Sqlite.ash_repo/2
  end

  attributes do
    attribute :id, :string, primary_key?: true, allow_nil?: false

    attribute :state, :atom,
      allow_nil?: false,
      default: :queued,
      constraints: [one_of: [:queued, :running]]

    attribute :lock_version, :integer, allow_nil?: false, default: 1
  end

  actions do
    defaults [:read, create: [:id]]

    update :transition do
      primary? true
      accept [:state]
      require_atomic? false
      change optimistic_lock(:lock_version)
    end
  end
end

defmodule JidokaTest.Jobs do
  @moduledoc false
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource JidokaTest.Job
  end
end

defmodule JidokaTest.Agents.BoundJob do
  @moduledoc false
  use Jido.Agent, name: "bound_job", plugins: [Jido.Plugin.FSM]
  import AshJido.State, only: [ash: 2]
  alias JidokaTest.Actions.SessionReply

  state do
    ash(JidokaTest.Job, fsm: :state)
  end

  state_machine do
    initial :queued
    transition :start, from: :queued, route: :start, to: :running
    transition :finish, from: :running, route: :finish, to: :queued
  end

  routes do
    signal_source "/fixture/job"

    route "job.start", SessionReply, as: :start do
      state(:unchanged)
      reply("job.result", from: output())
    end

    route "job.finish", SessionReply, as: :finish do
      state(:unchanged)
      reply("job.result", from: output())
    end
  end
end
