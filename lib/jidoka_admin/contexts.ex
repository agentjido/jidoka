defmodule JidokaAdmin.Contexts do
  @moduledoc false

  alias Jidoka.{Accounts, Agents, Chat, Inference, Runtime, Settings, Storage, System}
  alias JidokaAdmin.Operations

  @pages [
    accounts: "Accounts",
    agents: "Agents",
    chat: "Chat",
    inference: "Inference",
    realm: "Realm",
    runtime: "Runtime",
    settings: "Settings",
    storage: "Storage",
    system: "System"
  ]

  @page_size 25
  @resident_partitions [{"agents", "Agents"}, {"chat", "Chat"}]

  @doc "Lists the context pages in the Admin interface."
  def pages, do: @pages

  @doc "Runs the requested inference or object storage check."
  def check(:inference) do
    sources = Map.new(Inference.provider_statuses(), &{&1.id, &1.source})
    {:ok, {Inference.scan(), sources}}
  end

  def check(:storage), do: Storage.health()

  @doc "Returns whether a check is available for the context."
  def check?(:inference), do: true
  def check?(:storage), do: Storage.object_storage_enabled?()

  @doc "Builds the Admin panels for a check result."
  def check_panels(:inference, {:ok, {assessment, sources}}) do
    model_counts = Enum.frequencies_by(assessment.models, & &1.provider)

    rows =
      assessment.findings
      |> Enum.sort_by(& &1.kind)
      |> Enum.map(&source_row(&1, sources, model_counts))

    scan =
      table(
        :scan,
        "Source scan",
        ["Source", "Kind", "Status", "Credential source", "Models"],
        rows
      )
      |> describe(
        "Checks local servers and harnesses. Provider rows show a configured credential when Jidoka can identify its source."
      )

    [scan, local_models(assessment.local_servers)]
  end

  def check_panels(:inference, result) do
    [
      facts(:scan, "Source scan", result),
      facts(:local_models, "Discovered local models", result)
    ]
  end

  def check_panels(:storage, {:ok, %{enabled: true} = health}) do
    [
      facts(:object_storage_status, "Object storage status", [
        ["Status", "Reachable"],
        ["Encryption", health.encryption]
      ])
    ]
  end

  def check_panels(:storage, {:ok, %{enabled: false}}) do
    [facts(:object_storage_status, "Object storage status", [["Status", "Disabled"]])]
  end

  def check_panels(:storage, result),
    do: [facts(:object_storage_status, "Object storage status", result)]

  defp local_models(servers) do
    rows =
      for %{ready: true} = server <- servers, model <- server.models do
        known? = match?({:ok, _entry}, LLMDB.model({server.id, model}))
        [server.name, "#{server.id}:#{model}", known?]
      end

    models = if rows == [], do: {:empty, "No local server reported models."}, else: rows
    table(:local_models, "Discovered local models", ["Server", "Model ID", "In catalog"], models)
  end

  defp source_row(%{kind: :provider} = finding, sources, model_counts) do
    source = sources[finding.id]
    models = Map.get(model_counts, to_string(finding.id), 0)

    case source do
      source when source in [:stored, :environment] ->
        [finding.name, finding.kind, "Credential configured", source, models]

      _other ->
        [finding.name, finding.kind, "Catalog listed", nil, models]
    end
  end

  defp source_row(finding, _sources, _counts) do
    [finding.name, finding.kind, finding.status, nil, finding[:model_count]]
  end

  @doc "Loads the data for an Admin context page."
  def load(:accounts, _query) do
    account = Accounts.owner()

    owner =
      case account do
        {:ok, nil} ->
          [["Status", "Unclaimed"]]

        {:ok, owner} ->
          [["Status", "Claimed"], ["Account ID", owner.id], ["Created", owner.inserted_at]]

        {:error, _reason} = error ->
          error
      end

    access =
      case account do
        {:ok, nil} -> {:empty, "No owner account is set up."}
        {:ok, %{id: id}} -> owner_access_rows(Accounts.owner_access_counts(id))
        {:error, _reason} = error -> error
      end

    sign_in = Accounts.sign_in_configuration()

    [
      facts(:sign_in, "Sign-in configuration", [
        ["Authentication profile", sign_in.profile],
        ["Owner email configured", sign_in.owner_configured?],
        ["Local device sign-in", sign_in.local_device?],
        ["Password registration", sign_in.password_registration?],
        ["Email delivery", sign_in.email_delivery?],
        ["OAuth providers", names(sign_in.oauth_providers)]
      ]),
      facts(:owner, "Owner account", owner),
      facts(:owner_access, "Owner access", access)
    ]
  end

  def load(:agents, query) do
    saved =
      for_rows(Jidoka.list_agent_definitions(), fn agent ->
        [
          agent.document["name"],
          link(:agents, %{agent: agent.id}, agent.id),
          agent.definition_version,
          agent.created_at
        ]
      end)

    agents =
      table(:definitions, "Saved definitions", ["Name", "Agent ID", "Revision", "Saved"], saved)

    capabilities =
      Agents.capabilities()
      |> Enum.frequencies_by(&{&1["kind"], get_in(&1, ["readiness", "available"])})
      |> Enum.sort()
      |> Enum.map(fn {{kind, available?}, total} -> [kind, available?, total] end)

    catalog =
      table(:capabilities, "Capability catalog summary", ["Kind", "Ready", "Count"], capabilities)

    case query_value(query, "agent", 64) do
      nil ->
        [agents, catalog]

      id ->
        [agents, agent_runtime(id), revision_history(id), revision_comparison(id, query), catalog]
    end
  end

  def load(:chat, query) do
    work =
      for_rows(Chat.reply_work_counts(), fn {status, count} ->
        [status, count]
      end)

    counts = table(:reply_work, "Reply work", ["State", "Turns"], work)

    runtime = Runtime.configuration_status()

    worker =
      facts(:reply_worker, "Reply processing", [
        ["Worker running", runtime.reply_worker_running?],
        ["Next eligible reply", next_chat_retry(Chat.reply_work(:next_retry_at))]
      ])

    [worker, counts | chat_rooms(query)]
  end

  def load(:inference, query) do
    {missing_credentials, provider_statuses} =
      Enum.split_with(Inference.provider_statuses(), &(&1.source == :missing))

    providers =
      Enum.map(provider_statuses, fn provider ->
        [provider.name, provider.env_var, provider.source, provider.model_count]
      end)

    aliases =
      for_rows(Inference.list_model_aliases(), fn {name, model} ->
        [name, model]
      end)

    usage =
      for_rows(Inference.list_usage(@page_size), fn request ->
        [
          request.inserted_at,
          request.operation,
          request.model,
          request.status,
          request.total_tokens,
          milliseconds(request.duration_us)
        ]
      end)

    [
      model_configuration(),
      table(:model_aliases, "Configured model aliases", ["Alias", "Model"], aliases),
      table(
        :providers,
        "Provider credentials",
        ["Provider", "Environment variable", "Current source", "Catalog models"],
        providers
      )
      |> describe(
        "Providers with a known or unconfirmed credential source. #{length(missing_credentials)} catalog providers have no credential."
      ),
      inference_trends(query["window"]),
      table(
        :inference_usage,
        "Recent inference requests",
        ["Time", "Operation", "Model", "Status", "Tokens", "Latency"],
        usage
      )
    ]
  end

  def load(:realm, _query) do
    profiles = Jidoka.list_realm_profiles()

    realms =
      with {:ok, configured} <- profiles do
        by_id = Map.new(configured, &{&1.id, &1})
        for_rows(Jidoka.list_realms(), &realm_row(&1, by_id[&1.profile_id]))
      end

    profile_rows =
      for_rows(profiles, fn profile ->
        [profile.id, profile.name, profile.provider, profile.config["access"]]
      end)

    [
      table(
        :realms,
        "Realm definitions",
        [
          "Realm ID",
          "Profile",
          "Requested access",
          "Access for new opens",
          "File tree",
          "Archived"
        ],
        realms
      ),
      table(
        :realm_profiles,
        "Realm profiles",
        ["Profile ID", "Name", "Provider", "Access limit"],
        profile_rows
      )
    ]
  end

  def load(:runtime, query) do
    config = Runtime.configuration_status()
    residents = Runtime.resident_agents()

    [
      facts(:runtime_config, "Runtime configuration and services", [
        ["Configured namespace", config.namespace],
        ["Persistence adapter", if(config.persistence, do: inspect(config.persistence))],
        ["Jido runtime running", config.runtime_running?],
        ["Chat reply worker running", config.reply_worker_running?]
      ]),
      durable_instances(query)
    ] ++
      instance_details(query) ++ [runtime_load(residents), resident_instances(residents, query)]
  end

  def load(:settings, _query) do
    system_settings = Settings.list()

    owner_settings =
      case Accounts.owner() do
        {:ok, nil} -> {:ok, %{}}
        {:ok, %{id: id}} -> Settings.list_for_user(id)
        {:error, _reason} = error -> error
      end

    [
      table(
        :configuration_sources,
        "Configuration sources",
        ["Setting", "Configured", "Running", "Source", "When changes apply"],
        Operations.configuration()
      ),
      table(
        :effective_settings,
        "Saved settings and precedence",
        ["Key", "System value", "Owner override", "Effective scope"],
        effective_settings(system_settings, owner_settings)
      )
      |> describe(
        "For settings resolved for the owner, an owner override takes precedence over a system setting."
      )
    ]
  end

  def load(:storage, _query) do
    {checkpoints, _options} = Storage.checkpoint_adapter()
    object_config = Storage.object_storage_configuration()

    database =
      facts(:database, "Database backend", [
        ["Build target", Storage.target()],
        ["Repository", inspect(Storage.repo())],
        ["Ash data layer", inspect(Storage.data_layer())],
        ["Checkpoint adapter", inspect(checkpoints)]
      ])

    objects =
      facts(:object_storage, "Object storage configuration", [
        ["S3 enabled", object_config.enabled?],
        ["Region", object_config.region],
        ["Required encryption", object_config.encryption]
      ])

    [
      database,
      objects,
      definition_health(Agents.definition_counts()),
      migration_status(),
      checkpoint_usage(),
      checkpoint_sample(),
      missing_references()
    ]
  end

  def load(:system, _query) do
    definition_status =
      if match?({:ok, _}, Agents.definition_counts()), do: "Readable", else: "Unavailable"

    upgrades = System.upgrade_status()
    config = System.configuration()

    uptime =
      Elixir.System.convert_time_unit(
        :erlang.monotonic_time() - :erlang.system_info(:start_time),
        :native,
        :second
      )

    [
      facts(:system_status, "Application status", [
        ["Installed version", upgrades.installed],
        ["OTP release", List.to_string(:erlang.system_info(:otp_release))],
        ["VM uptime", uptime_text(uptime)],
        ["Definition storage", definition_status]
      ]),
      facts(:system_config, "Startup configuration", [
        ["Start Jidoka services on boot", config.autostart?],
        ["Upgrade source configured", config.upgrade_source_configured?]
      ]),
      service_history(),
      facts(:upgrade_status, "Upgrade checks", [
        ["Upgrade worker running", config.upgrade_worker_running?],
        ["Automatic checks", upgrades.automatic?],
        ["Last result", upgrades.status],
        ["Last checked", unix_time(upgrades.last_checked_at)],
        ["Available version", upgrades.update && upgrades.update.version]
      ])
    ]
  end

  defp owner_access_rows({:ok, counts}) do
    [
      ["Active host bindings", counts.host_bindings],
      ["Active Link credentials", counts.link_credentials]
    ]
  end

  defp owner_access_rows({:error, _reason} = error), do: error

  defp names([]), do: "None configured"
  defp names(values), do: Enum.map_join(values, ", ", &display/1)

  defp agent_runtime(id) do
    rows =
      with {:ok, status} <- Runtime.agent_status(id) do
        [
          ["Saved revision", status.saved_definition_version],
          ["Running revision", status[:definition_version]],
          ["Residency", status.residency],
          ["Revision update", revision_update(status)],
          ["Turn history", navigate(:traces, %{agent: id}, "View Agent traces")],
          [
            "Runtime",
            navigate(:runtime, %{partition: "agents", id: id}, "View resident instance")
          ]
        ]
      end

    facts(:agent_runtime, "Revision and residency for #{id}", rows)
  end

  defp revision_update(%{
         residency: :active,
         definition_version: active,
         saved_definition_version: saved
       })
       when active != saved,
       do: "Saved revision differs from the running revision. Activate it to apply it."

  defp revision_update(_status), do: nil

  defp resident_link(%{partition: "Chat", id: id}), do: navigate(:chat, %{room: id}, id)
  defp resident_link(%{id: "instance:" <> _ = id}), do: link(:runtime, %{instance: id}, id)
  defp resident_link(%{id: id}), do: navigate(:agents, %{agent: id}, id)

  defp runtime_turn("reply_" <> _id = turn), do: navigate(:traces, %{turn: turn}, turn)
  defp runtime_turn(turn), do: turn

  @work_states ~w(idle running waiting completed failed unknown)a

  @doc "Retains the three supported filters when an administrator changes the selection."
  def instance_filters(query) do
    for key <- ~w(definition revision state), value = query_value(query, key, 64), into: %{} do
      {key, value}
    end
  end

  defp durable_instances(query) do
    filters = instance_filters(query)
    cursor = query_value(query, "after", 129)

    opts = [
      definition_id: filters["definition"],
      definition_version: version_filter(filters["revision"]),
      work_state: state_filter(filters["state"]),
      after: cursor,
      limit: @page_size
    ]

    {rows, links} =
      case Runtime.list_agent_instances(Keyword.reject(opts, fn {_, value} -> is_nil(value) end)) do
        {:ok, page} ->
          links =
            []
            |> maybe_page_link(cursor, "First page", path(:runtime, filters))
            |> maybe_page_link(
              page.next,
              "Next page",
              path(:runtime, Map.put(filters, "after", page.next))
            )

          selection = if cursor, do: Map.put(filters, "after", cursor), else: filters
          {instance_rows(page.instances, selection), links}

        {:error, _} = error ->
          {error, []}
      end

    table(
      :instances,
      "Durable instances",
      [
        "Instance ID",
        "Definition",
        "Revision",
        "Work state",
        "Residency",
        "Current wait",
        "Next wake",
        "Last outcome",
        "History"
      ],
      rows,
      links
    )
    |> Map.put(:work_states, for(state <- @work_states, do: {display(state), to_string(state)}))
    |> describe(
      "Select an instance to see its Turn, waits and history. Inspection keeps stopped Agents inactive."
    )
  end

  defp instance_rows([], filters) when map_size(filters) == 0,
    do: {:empty, "No durable instances yet."}

  defp instance_rows([], _filters), do: {:empty, "No instances match these filters."}
  defp instance_rows(rows, filters), do: Enum.map(rows, &instance_row(&1, filters))

  defp version_filter(nil), do: nil

  defp version_filter(value) do
    case Integer.parse(value) do
      {version, ""} -> version
      _ -> :invalid
    end
  end

  defp state_filter(nil), do: nil
  defp state_filter(value), do: Enum.find(@work_states, :invalid, &(to_string(&1) == value))

  defp instance_row(row, filters) do
    [
      link(:runtime, Map.put(filters, "instance", row.agent_id), row.agent_id),
      navigate(:agents, %{agent: row.definition_id}, row.definition_id),
      row.definition_version,
      row.work_state,
      row.residency,
      wait_label(row.waits),
      wake_time(row.next_wake),
      row.last_outcome,
      navigate(:sessions, %{agent: row.agent_id}, "Sessions")
    ]
  end

  defp wait_label([]), do: nil
  defp wait_label(waits), do: Enum.map_join(waits, ", ", &Enum.join(&1.path, " / "))

  defp wake_time(nil), do: nil
  defp wake_time(time), do: DateTime.from_unix!(time, :millisecond)

  defp instance_details(query) do
    case query_value(query, "instance", 129) do
      nil ->
        []

      id ->
        rows =
          with {:ok, row} <- Runtime.get_agent_instance(id) do
            [
              ["Instance ID", row.agent_id],
              ["Definition", navigate(:agents, %{agent: row.definition_id}, row.definition_id)],
              ["Revision", row.definition_version],
              ["Work state", row.work_state],
              ["Residency", row.residency],
              ["Turn ID", row.turn_id],
              ["Next wake", wake_time(row.next_wake)],
              ["Last outcome", row.last_outcome],
              [
                "Latest Session",
                if(row.session_id,
                  do: navigate(:traces, %{session: row.session_id}, "View trace")
                )
              ],
              ["History", navigate(:sessions, %{agent: row.agent_id}, "All Sessions")]
            ] ++ Enum.map(row.waits, fn wait -> ["Wait · " <> wait_label([wait]), wait.id] end)
          end

        [facts(:instance, "Instance details", rows)]
    end
  end

  defp runtime_load(result) do
    rows =
      with {:ok, residents} <- result do
        groups = Enum.group_by(residents, & &1.partition)

        for {_key, label} <- @resident_partitions do
          entries = Map.get(groups, label, [])

          [
            label,
            length(entries),
            Enum.count(entries, & &1[:ready?]),
            Enum.count(entries, & &1[:active_turn_id]),
            Enum.sum(Enum.map(entries, &(&1[:queue_depth] || 0))),
            Enum.count(entries, &(&1.residency == :unavailable))
          ]
        end
      end

    table(
      :resident_load,
      "Load by partition",
      ["Partition", "Residents", "Ready", "Active turns", "Queued work", "Status unavailable"],
      rows
    )
    |> describe("Turn and queue counts use the resident instances that report status.")
  end

  defp resident_instances(result, query) do
    id = query_value(query, "id", 255)
    partition = Enum.find(@resident_partitions, fn {key, _label} -> query["partition"] == key end)
    {key, label} = partition || {nil, nil}

    rows =
      with {:ok, residents} <- result do
        for agent <- residents,
            is_nil(label) or agent.partition == label,
            is_nil(id) or agent.id == id do
          [
            resident_link(agent),
            agent.partition,
            agent[:namespace],
            agent.residency,
            agent[:ready?],
            agent[:work_state],
            agent[:queue_depth],
            runtime_turn(agent[:active_turn_id])
          ]
        end
      end

    rows = if rows == [], do: {:empty, "No resident instances match this view."}, else: rows

    filters =
      for {partition_key, name} <- [{nil, "All"} | @resident_partitions] do
        %{
          label: name,
          path: path(:runtime, %{partition: partition_key}),
          current?: key == partition_key
        }
      end

    links = if id, do: [{"Clear instance filter", path(:runtime, %{partition: key})}], else: []

    table(
      :residents,
      "Resident instances",
      [
        "Instance ID",
        "Partition",
        "Namespace",
        "Residency",
        "Ready",
        "Work state",
        "Queue depth",
        "Active turn"
      ],
      rows,
      links
    )
    |> Map.put(:filters, filters)
    |> describe(if(id, do: "Instance #{id}"))
  end

  defp next_chat_retry({:ok, nil}), do: "No pending replies"
  defp next_chat_retry({:ok, 0}), do: "Now"
  defp next_chat_retry({:ok, time}), do: DateTime.from_unix!(time, :millisecond)
  defp next_chat_retry({:error, _reason}), do: "Unavailable"

  defp model_configuration do
    {model, effort} =
      case Agents.operator_version() do
        {:ok, %{saved: saved}} -> {saved.model, saved.reasoning_effort}
        {:error, :agent_not_found} -> {"Not configured", nil}
        {:error, _reason} -> {"Unavailable", nil}
      end

    dictation = Inference.dictation_model()

    facts(:inference_config, "Model configuration", [
      ["Saved Operator model", model],
      ["Saved Operator reasoning effort", effort],
      ["Saved dictation model", saved_dictation_model(Settings.get("dictation.model"))],
      ["Effective dictation model", if(dictation, do: dictation.model, else: "Off")]
    ])
  end

  defp saved_dictation_model({:ok, model}) when is_binary(model), do: model
  defp saved_dictation_model({:error, :setting_not_found}), do: "Not configured"
  defp saved_dictation_model(_other), do: "Unavailable"

  defp realm_row(realm, profile) do
    {access, tree} =
      case Jidoka.Realm.inspection(realm, profile) do
        {:ok, state} -> {state.access, state.tree}
        {:error, _reason} -> {:unavailable, :unavailable}
      end

    [realm.id, realm.profile_id, realm.config["access"], access, tree, realm.archived]
  end

  defp revision_history(id) do
    history =
      for_rows(Jidoka.agent_definition_history(id), fn revision ->
        [
          revision.definition_version,
          revision[:restored_from_definition_version],
          revision.created_at
        ]
      end)

    table(
      :revision_history,
      "Revisions for #{id}",
      ["Revision", "Restored from", "Saved"],
      history
    )
  end

  defp revision_comparison(id, query) do
    case Jidoka.agent_definition_history(id) do
      {:ok, history} ->
        versions = Enum.map(history, & &1.definition_version)
        latest = List.last(versions)
        previous = Enum.at(versions, -2) || latest
        left = select_version(query["from"], versions, previous)
        right = select_version(query["to"], versions, latest)

        table(
          :revision_comparison,
          "Compare saved revisions",
          ["Field", "Revision #{left}", "Revision #{right}", "Change"],
          for_rows(Operations.comparison(id, left, right), &Function.identity/1)
        )
        |> Map.put(:comparison, %{
          versions: Enum.reverse(versions),
          params: %{"agent" => id, "from" => left, "to" => right}
        })

      {:error, _reason} = error ->
        table(:revision_comparison, "Compare saved revisions", [], error)
    end
  end

  defp select_version(value, versions, fallback)
       when is_binary(value) and byte_size(value) <= 12 do
    case Integer.parse(value) do
      {version, ""} -> if version in versions, do: version, else: fallback
      _invalid -> fallback
    end
  end

  defp select_version(_value, _versions, fallback), do: fallback

  defp chat_rooms(query) do
    cursor = query_value(query, "after", 255)

    case Accounts.owner() do
      {:ok, nil} ->
        [table(:rooms, "Owner-visible rooms", [], {:empty, "No owner account is set up."})]

      {:ok, %{id: owner}} ->
        list_chat_rooms({:human, owner}, cursor, query_value(query, "room", 255))

      {:error, _reason} = error ->
        [table(:rooms, "Owner-visible rooms", [], error)]
    end
  end

  defp list_chat_rooms(owner, cursor, selected) do
    case Chat.list_rooms(owner, limit: @page_size, after: cursor || "") do
      {:ok, %{rooms: rooms, next: next}} ->
        rows =
          Enum.map(rooms, fn room ->
            [
              link(:chat, %{after: cursor, room: room.id}, room.id),
              room.kind,
              room.status,
              length(room.agents),
              room.inserted_at
            ]
          end)

        links =
          []
          |> maybe_page_link(cursor, "First page", path(:chat, %{}))
          |> maybe_page_link(next, "Next page", path(:chat, %{after: next}))

        rooms =
          table(
            :rooms,
            "Owner-visible rooms",
            ["Room ID", "Kind", "Status", "Agents", "Created"],
            rows,
            links
          )

        if selected, do: [rooms | room_details(owner, selected)], else: [rooms]

      {:error, _reason} = error ->
        [table(:rooms, "Owner-visible rooms", [], error)]
    end
  end

  defp room_details(owner, id) do
    case Chat.get_room(owner, id) do
      {:ok, room} ->
        details =
          facts(:room_details, "Selected room", [
            ["Room ID", room.id],
            ["Status", room.status],
            ["Configuration revision", room[:revision]],
            ["Access", room[:access]],
            ["Participants", if(room[:participants], do: length(room.participants))],
            ["Agent IDs", Enum.map_join(room.agents, ", ", & &1.agent_id)],
            ["Turn history", navigate(:traces, %{room: id}, "View room traces")],
            ["Runtime", navigate(:runtime, %{partition: "chat", id: id}, "View room instance")]
          ])

        policies =
          Enum.map(room.agents, fn agent ->
            [navigate(:agents, %{agent: agent.agent_id}, agent.agent_id), agent.response_policy]
          end)

        [
          details,
          table(:room_policies, "Agent response policies", ["Agent ID", "Policy"], policies)
        ]

      {:error, _reason} = error ->
        [facts(:room_details, "Selected room", error)]
    end
  end

  defp inference_trends(window) do
    {key, label, result} = Operations.trends(window)

    rows =
      for_rows(result, fn group ->
        [
          group.provider || "Unresolved",
          group.model || "Unresolved",
          group.requests,
          group.errors,
          group.cancelled,
          group.tokens,
          group.measured_tokens,
          Operations.milliseconds(group.average_us),
          Operations.milliseconds(group.max_us)
        ]
      end)

    limited? = is_list(rows) and length(rows) > 100
    visible = if is_list(rows), do: Enum.take(rows, 100), else: rows
    note = if limited?, do: " Showing the top 100 groups by request count.", else: ""

    table(
      :inference_trends,
      "Inference trends",
      [
        "Provider",
        "Model",
        "Requests",
        "Errors",
        "Cancelled",
        "Tokens",
        "Token samples",
        "Mean",
        "Max"
      ],
      visible
    )
    |> describe(
      "#{label}. Counts include recorded requests in the window. Tokens use requests that reported usage.#{note}"
    )
    |> Map.put(
      :windows,
      for(
        {value, title, _seconds} <- Operations.windows(),
        do: {title, path(:inference, %{window: value}), key == value}
      )
    )
  end

  defp migration_status do
    rows =
      for_rows(Storage.migration_status(), fn {state, version, name} -> [version, name, state] end)

    table(:migrations, "Schema migrations", ["Version", "Migration", "Status"], rows)
  end

  defp checkpoint_usage do
    rows =
      with {:ok, stats} <- Storage.checkpoint_usage() do
        [
          ["Checkpoint records", stats.count],
          ["Total stored bytes", stats.bytes || 0],
          ["Largest record in bytes", stats.largest_bytes || 0]
        ]
      end

    facts(:checkpoint_usage, "Checkpoint storage", rows)
  end

  defp checkpoint_sample do
    rows =
      for_rows(Operations.checkpoint_sample(), fn
        {work, {:ok, session}} ->
          [
            navigate(:traces, %{session: session.id}, session.id),
            session.checkpoint_head_bytes,
            next_chat_retry({:ok, session.updated_at}),
            checkpoint_age(session.updated_at),
            "Readable",
            navigate(:traces, %{turn: work.id}, "View Turn")
          ]

        {work, {:error, reason}} ->
          [
            work.session_id,
            nil,
            nil,
            nil,
            if(reason == :session_not_found, do: "Missing", else: "Unreadable"),
            navigate(:traces, %{turn: work.id}, "View Turn")
          ]
      end)

    table(
      :checkpoint_sample,
      "Recent Chat Session checkpoints",
      ["Session", "Head bytes", "Last updated", "Age", "State", "Related Turn"],
      rows
    )
    |> describe("Checks up to 20 distinct Sessions from the latest successful Chat Turns.")
  end

  defp checkpoint_age(updated_at) when is_integer(updated_at) do
    seconds = max(div(Elixir.System.system_time(:millisecond) - updated_at, 1_000), 0)
    "#{seconds}s"
  end

  defp checkpoint_age(_updated_at), do: nil

  defp missing_references do
    rows =
      for_rows(Chat.reply_missing_references(), fn row ->
        [
          navigate(:traces, %{turn: row.id}, row.id),
          row.room_id,
          row.agent_id,
          row.room_missing?,
          row.trigger_missing?
        ]
      end)

    table(
      :missing_references,
      "Missing Chat references",
      ["Turn", "Room ID", "Agent ID", "Room missing", "Trigger missing"],
      if(rows == [], do: {:empty, "No missing Room or trigger references."}, else: rows)
    )
  end

  defp service_history do
    rows =
      System.admin_events(:services)
      |> Enum.reverse()
      |> Enum.take(50)
      |> Enum.map(fn event ->
        [
          next_chat_retry({:ok, event.at}),
          event.service,
          event.stage,
          if(id = event[:turn_id], do: navigate(:traces, %{turn: id}, id)),
          event[:reason]
        ]
      end)

    table(
      :service_history,
      "Service history",
      ["Time", "Service", "Event", "Turn", "Reason"],
      rows
    )
    |> describe("Shows the latest 50 observed service and queue events from this server process.")
  end

  defp effective_settings(system_result, owner_result) do
    with {:ok, system} <- system_result, {:ok, owner} <- owner_result do
      system
      |> Map.merge(owner)
      |> Map.keys()
      |> Enum.sort()
      |> Enum.map(fn key ->
        [
          key,
          value_at(system, key),
          value_at(owner, key),
          if(Map.has_key?(owner, key), do: "Owner", else: "System")
        ]
      end)
    end
  end

  defp value_at(settings, key) do
    case Map.fetch(settings, key) do
      {:ok, value} -> setting_value(key, value)
      :error -> nil
    end
  end

  defp setting_value(key, value)
       when key in ["onboarding.completed", "updates.automatic_checks"] and is_boolean(value),
       do: value

  defp setting_value(_key, value) when is_binary(value), do: "Text"
  defp setting_value(_key, value) when is_boolean(value), do: "Boolean"
  defp setting_value(_key, value) when is_number(value), do: "Number"
  defp setting_value(_key, value) when is_list(value), do: "List"
  defp setting_value(_key, value) when is_map(value), do: "Object"
  defp setting_value(_key, nil), do: "Empty"

  defp definition_health({:ok, counts}) do
    facts(:definition_health, "Definition storage", [
      ["Status", "Readable"],
      ["Saved Agents", counts.agent_count],
      ["Saved revisions", counts.revision_count]
    ])
  end

  defp definition_health(_health) do
    facts(:definition_health, "Definition storage", {:error, :unavailable})
  end

  defp query_value(query, key, max_size) do
    case query[key] do
      value when is_binary(value) and byte_size(value) in 1..max_size//1 -> value
      _invalid -> nil
    end
  end

  defp maybe_page_link(links, nil, _label, _path), do: links
  defp maybe_page_link(links, _cursor, label, path), do: links ++ [{label, path}]

  defp link(page, query, label), do: {:patch, path(page, query), label}
  defp navigate(page, query, label), do: {:navigate, path(page, query), label}

  defp path(page, query) do
    url = "/admin/#{page}"
    query = Map.reject(query, fn {_key, value} -> is_nil(value) end)
    if map_size(query) == 0, do: url, else: url <> "?" <> URI.encode_query(query)
  end

  defp for_rows({:ok, %{} = rows}, map_row), do: rows |> Enum.sort() |> Enum.map(map_row)
  defp for_rows({:ok, rows}, map_row), do: Enum.map(rows, map_row)
  defp for_rows({:error, _reason} = error, _map_row), do: error

  defp facts(id, title, rows), do: table(id, title, ["Item", "Value"], rows)

  defp table(id, title, columns, result, links \\ []) do
    {state, rows, message} =
      case result do
        {:error, _reason} -> {:unavailable, [], "This data is unavailable."}
        :pending -> {:pending, [], "Checking current status…"}
        {:empty, message} -> {:empty, [], message}
        [] -> {:empty, [], "No records."}
        rows -> {:ready, Enum.map(rows, &Enum.map(&1, fn cell -> display(cell) end)), nil}
      end

    %{
      id: id,
      title: title,
      columns: columns,
      rows: rows,
      state: state,
      message: message,
      description: nil,
      links: links
    }
  end

  defp describe(panel, description), do: %{panel | description: description}

  defp display(nil), do: "—"
  defp display(true), do: "Yes"
  defp display(false), do: "No"
  defp display(%DateTime{} = time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M:%S UTC")
  defp display(%Decimal{} = value), do: Decimal.to_string(value)
  defp display(value) when is_atom(value), do: Phoenix.Naming.humanize(value)
  defp display(value), do: value

  defp milliseconds(nil), do: nil
  defp milliseconds(micros), do: "#{div(micros, 1_000)} ms"

  defp unix_time(nil), do: nil
  defp unix_time(seconds), do: DateTime.from_unix!(seconds)

  defp uptime_text(seconds) do
    days = div(seconds, 86_400)
    hours = rem(div(seconds, 3_600), 24)
    minutes = rem(div(seconds, 60), 60)
    "#{days}d #{hours}h #{minutes}m"
  end
end
