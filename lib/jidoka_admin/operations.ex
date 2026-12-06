defmodule JidokaAdmin.Operations do
  @moduledoc false

  alias Jidoka.{Agents, Chat, Inference, Realm, Runtime, Settings, Storage, System}

  @windows [
    {"1h", "Last hour", 3_600},
    {"24h", "Last 24 hours", 86_400},
    {"7d", "Last 7 days", 604_800}
  ]

  @doc "Lists the time ranges available for inference usage trends."
  def windows, do: @windows

  @doc "Loads inference usage for the selected time range."
  def trends(key) do
    {key, label, seconds} = Enum.find(@windows, &match?({^key, _, _}, &1)) || Enum.at(@windows, 1)
    now = DateTime.utc_now()
    {key, label, Inference.usage_trends(DateTime.add(now, -seconds), now)}
  end

  @doc "Summarizes the runtime, system, and upgrade configuration."
  def configuration do
    runtime = Runtime.configuration_status()
    system = System.configuration()
    upgrades = System.upgrade_status()

    {automatic, source} =
      case Settings.get("updates.automatic_checks") do
        {:ok, value} when is_boolean(value) -> {value, "System setting"}
        {:error, :setting_not_found} -> {true, "Built-in default"}
        _error -> {nil, "Unavailable"}
      end

    [
      [
        "Jido runtime",
        runtime.enabled?,
        runtime.runtime_running?,
        source(runtime.enabled_source, "JIDOKA_RUNTIME_ENABLED"),
        "Server restart"
      ],
      [
        "Start services on boot",
        system.autostart?,
        nil,
        "Application configuration",
        "Next server start"
      ],
      [
        "Automatic upgrade checks",
        automatic,
        if(system.upgrade_worker_running?, do: upgrades.automatic?),
        source,
        "Applies when saved through upgrade settings"
      ],
      ["Database target", Storage.target(), Storage.target(), "Build configuration", "New build"]
    ]
  end

  @doc "Compares two saved revisions of an Agent definition."
  def comparison(agent, left, right) do
    with {:ok, baseline} <- Agents.inspection_revision(agent, left),
         {:ok, selected} <- Agents.inspection_revision(agent, right) do
      {:ok, comparison_rows(baseline, selected)}
    end
  end

  defp comparison_rows(left, right) do
    l_fields = revision_fields(left)
    r_fields = revision_fields(right)

    Enum.zip(l_fields, r_fields)
    |> Enum.map(fn {{label, before}, {_label, next}} ->
      [label, before, next, if(before == next, do: "Same", else: "Changed")]
    end)
  end

  defp revision_fields(revision) do
    capabilities =
      revision.capabilities
      |> Enum.map(&"#{&1["kind"]} · #{&1["id"]}@#{&1["vsn"]}")
      |> Enum.sort()
      |> Enum.join(", ")

    plugins =
      revision.plugins |> Enum.map(&"#{&1["id"]}@#{&1["vsn"]}") |> Enum.sort() |> Enum.join(", ")

    [
      {"Name", revision.name},
      {"Model", get_in(revision.model, ["model"])},
      {"Reasoning effort", get_in(revision.model, ["options", "reasoning_effort"])},
      {"Capabilities", if(capabilities == "", do: "None", else: capabilities)},
      {"Declared plugins", if(plugins == "", do: "None", else: plugins)},
      {"Realm bindings", realm_bindings(revision.realm_plugins)}
    ]
  end

  defp realm_bindings([]), do: "None"

  defp realm_bindings(realms) do
    for realm <- realms do
      label = "#{realm.name} (#{realm.profile})"

      if realm.plugin == "jidoka/agents/operator/workspace",
        do: label <> " · " <> default_realm_access(),
        else: label <> " · access supplied at admission"
    end
    |> Enum.join(", ")
  end

  defp default_realm_access do
    with {:ok, realm} <- Realm.get("default"),
         {:ok, profile} <- Realm.get_profile(realm.profile_id),
         {:ok, %{access: access}} <- Realm.inspection(realm, profile) do
      "current default Realm access #{access}"
    else
      _unavailable -> "current default Realm access unavailable"
    end
  end

  @doc "Summarizes checkpoints from a sample of recent Chat work."
  def checkpoint_sample do
    with {:ok, rows} <- Chat.inspect_reply_work(:recent) do
      sampled =
        rows
        |> Enum.filter(
          &(&1.status in ["published", "done"] and is_nil(&1.failure) and &1.session_id)
        )
        |> Enum.uniq_by(& &1.session_id)
        |> Enum.take(20)

      {:ok,
       Enum.map(sampled, fn work ->
         {work, Runtime.session_trace(work.agent_id, work.session_id)}
       end)}
    end
  end

  @doc "Formats a duration in microseconds as milliseconds."
  def milliseconds(nil), do: nil
  def milliseconds(%Decimal{} = value), do: value |> Decimal.to_float() |> milliseconds()
  def milliseconds(value) when is_number(value), do: "#{Float.round(value / 1_000, 2)} ms"

  defp source(:environment, env), do: "Environment · #{env}"
  defp source(:application, _env), do: "Application configuration"
  defp source(:default, _env), do: "Built-in default"
end
