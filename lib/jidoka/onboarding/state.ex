defmodule Jidoka.Onboarding.State do
  @moduledoc false

  use Jidoka.Storage.Database.Resource,
    domain: Jidoka.Onboarding.Domain,
    authorizers: [Ash.Policy.Authorizer]

  @phases [:welcome, :owner_required, :connection_required, :provisioning, :complete]
  @connection_sources [:environment, :stored, :local]

  postgres do
    table("jidoka_onboarding_states")
    repo(Jidoka.Repo.Postgres)

    migration_types(
      id: {:varchar, 32},
      phase: {:varchar, 32},
      agent_name: {:varchar, 200},
      connection_source: {:varchar, 32},
      connection_provider: {:varchar, 255},
      connection_model: {:varchar, 512},
      owner_name: {:varchar, 200},
      owner_email: :citext
    )

    migration_defaults(
      id: ~s("global"),
      phase: ~s("welcome"),
      agent_name: ~s("Jido"),
      inserted_at: "nil",
      updated_at: "nil"
    )

    check_constraints do
      check_constraint(:id, "jidoka_onboarding_states_global_id", check: "id = 'global'")

      check_constraint(:phase, "jidoka_onboarding_states_phase",
        check:
          "phase IN ('welcome', 'owner_required', 'connection_required', 'provisioning', 'complete')"
      )

      check_constraint(:connection_source, "jidoka_onboarding_states_connection_source",
        check:
          "connection_source IS NULL OR connection_source IN ('environment', 'stored', 'local')"
      )

      check_constraint(:connection_source, "jidoka_onboarding_states_connection_complete",
        check:
          "(connection_source IS NULL AND connection_provider IS NULL AND connection_model IS NULL) OR " <>
            "(connection_source IS NOT NULL AND connection_provider IS NOT NULL AND connection_model IS NOT NULL)"
      )
    end
  end

  sqlite do
    table("jidoka_onboarding_states")
    repo(&Jidoka.Repo.Sqlite.ash_repo/2)

    migration_types(
      id: {:varchar, 32},
      phase: {:varchar, 32},
      agent_name: {:varchar, 200},
      connection_source: {:varchar, 32},
      connection_provider: {:varchar, 255},
      connection_model: {:varchar, 512},
      owner_name: {:varchar, 200},
      owner_email: :citext
    )

    migration_defaults(
      id: ~s("global"),
      phase: ~s("welcome"),
      agent_name: ~s("Jido"),
      inserted_at: "nil",
      updated_at: "nil"
    )
  end

  actions do
    defaults([:read])

    create :initialize_state do
      accept([])
      upsert?(true)
      upsert_fields([])
      return_skipped_upsert?(true)
    end

    update :start do
      accept([:agent_name])
      validate(attribute_equals(:phase, :welcome))
      change(filter(expr(phase == :welcome and is_nil(started_at))))
      change(set_attribute(:started_at, &DateTime.utc_now/0))
    end

    update :record_scan do
      accept([:connection_source, :connection_provider, :connection_model])
      validate(attribute_equals(:phase, :welcome))
      validate(present(:started_at))
      change(filter(expr(phase == :welcome)))
      change(set_attribute(:scan_completed_at, &DateTime.utc_now/0))
      change(set_attribute(:phase, :owner_required))
    end

    update :owner_with_connection do
      accept([])
      validate(attribute_equals(:phase, :owner_required))
      validate(present([:connection_source, :connection_provider, :connection_model]))
      change(filter(expr(phase == :owner_required)))
      change(set_attribute(:phase, :provisioning))
    end

    update :owner_without_connection do
      accept([])
      validate(attribute_equals(:phase, :owner_required))
      validate(absent([:connection_source, :connection_provider, :connection_model]))
      change(filter(expr(phase == :owner_required)))
      change(set_attribute(:phase, :connection_required))
    end

    update :confirm_connection do
      accept([])
      validate(attribute_in(:phase, [:owner_required, :provisioning]))
      validate(present([:connection_source, :connection_provider, :connection_model]))
      validate(absent([:connection_confirmed_at, :connection_verified_at]))

      change(
        filter(
          expr(
            phase in [:owner_required, :provisioning] and is_nil(connection_confirmed_at) and
              is_nil(connection_verified_at)
          )
        )
      )

      change(set_attribute(:connection_confirmed_at, &DateTime.utc_now/0))
    end

    update :record_owner_claim do
      accept([:owner_name, :owner_email])
      validate(attribute_in(:phase, [:owner_required, :provisioning]))
      validate(present(:connection_confirmed_at))
      validate(present([:owner_name, :owner_email]))

      change(
        filter(
          expr(phase in [:owner_required, :provisioning] and not is_nil(connection_confirmed_at))
        )
      )
    end

    update :select_connection do
      accept([:connection_source, :connection_provider, :connection_model])
      validate(attribute_equals(:phase, :connection_required))
      validate(present([:connection_source, :connection_provider, :connection_model]))
      change(filter(expr(phase == :connection_required)))
      change(set_attribute(:phase, :provisioning))
    end

    update :mark_connection_verified do
      accept([])
      validate(attribute_equals(:phase, :provisioning))
      validate(present([:connection_source, :connection_provider, :connection_model]))
      validate(present(:connection_confirmed_at))
      change(filter(expr(phase == :provisioning and is_nil(connection_verified_at))))
      change(set_attribute(:connection_verified_at, &DateTime.utc_now/0))
    end

    update :choose_connection do
      accept([:connection_source, :connection_provider, :connection_model])
      validate(attribute_in(:phase, [:owner_required, :provisioning]))
      validate(absent(:connection_confirmed_at))
      validate(absent(:connection_verified_at))
      validate(present([:connection_source, :connection_provider, :connection_model]))

      change(
        filter(
          expr(
            phase in [:owner_required, :provisioning] and is_nil(connection_confirmed_at) and
              is_nil(connection_verified_at)
          )
        )
      )
    end

    update :reset_connection do
      accept([])
      validate(attribute_equals(:phase, :provisioning))
      validate(absent(:connection_verified_at))
      change(filter(expr(phase == :provisioning and is_nil(connection_verified_at))))
      change(set_attribute(:connection_source, nil))
      change(set_attribute(:connection_provider, nil))
      change(set_attribute(:connection_model, nil))
      change(set_attribute(:connection_confirmed_at, nil))
      change(set_attribute(:phase, :connection_required))
    end

    update :complete do
      accept([])
      validate(attribute_equals(:phase, :provisioning))
      validate(present(:connection_verified_at))
      change(filter(expr(phase == :provisioning)))
      change(set_attribute(:completed_at, &DateTime.utc_now/0))
      change(set_attribute(:phase, :complete))
    end
  end

  attributes do
    attribute :id, :string do
      allow_nil?(false)
      primary_key?(true)
      default("global")
      writable?(false)
      constraints(max_length: 32)
    end

    attribute :phase, :atom do
      allow_nil?(false)
      default(:welcome)
      writable?(false)
      constraints(one_of: @phases)
    end

    attribute :agent_name, :string do
      allow_nil?(false)
      default("Jido")
      constraints(min_length: 1, max_length: 200)
    end

    attribute :started_at, :utc_datetime_usec do
      writable?(false)
    end

    attribute :scan_completed_at, :utc_datetime_usec do
      writable?(false)
    end

    attribute :connection_source, :atom do
      constraints(one_of: @connection_sources)
    end

    attribute :connection_provider, :string do
      constraints(min_length: 1, max_length: 255)
    end

    attribute :connection_model, :string do
      constraints(min_length: 1, max_length: 512)
    end

    attribute :connection_confirmed_at, :utc_datetime_usec do
      writable?(false)
    end

    attribute :connection_verified_at, :utc_datetime_usec do
      writable?(false)
    end

    attribute :owner_name, :string do
      constraints(min_length: 1, max_length: 200)
    end

    attribute :owner_email, :ci_string do
      constraints(max_length: 320)
    end

    attribute :completed_at, :utc_datetime_usec do
      writable?(false)
    end

    create_timestamp(:inserted_at)
    update_timestamp(:updated_at)
  end

  policies do
    policy always() do
      forbid_if(always())
    end
  end
end
