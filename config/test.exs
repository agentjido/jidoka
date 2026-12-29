import Config

secret_key_base = "EWfs+3WM5s9WgfrWO3gjprR/du5qoikF2VXIBOrBqwckjK9tH1KuQhDXy1kfjTjZ"
config :jidoka, dev_routes: true
config :jidoka, :jido_enabled, false
config :ash, :disable_async?, true
config :jidoka, Jidoka.Vault, key: :binary.copy(<<23>>, 32)
config :bcrypt_elixir, log_rounds: 1

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :jidoka, JidokaWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: secret_key_base,
  server: false

# In test we don't send emails
config :jidoka, Jidoka.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

binding_atoms =
  ~w(resource fsm definition_vsn initial terminal transitions from route to queued start running finish)a

binding_entries =
  for {kind, target} <-
        [{"plugin", AshJido.State}, {"plugin", Jido.Plugin.FSM}, {"atom", JidokaTest.Job}] ++
          Enum.map(binding_atoms, &{"atom", &1}) do
    id = "fixture/binding/" <> Atom.to_string(target)
    %{id: id, vsn: 1, kind: kind, target: target, label: id, description: nil}
  end

config :jidoka, Jidoka.Agents,
  connect: [{"fixture", JidokaTest.DefinitionConnector}],
  entries:
    [
      %{
        id: "fixture/review",
        vsn: 1,
        kind: "flow",
        target: JidokaTest.Agents.ReviewFlow,
        label: "Review a draft",
        description: "Waits for two decisions."
      },
      %{
        id: "fixture/service",
        vsn: 1,
        kind: "flow",
        target: JidokaTest.Agents.ServiceFlow,
        label: "Service reply",
        description: "Waits for a service reply and a separate timer."
      },
      %{
        id: "fixture/action-session",
        vsn: 1,
        kind: "agent",
        target: JidokaTest.Agents.ActionSessionAgent,
        label: "Action Session",
        description: "Uses a deterministic Action for Session replies."
      },
      %{
        id: "fixture/ai-session",
        vsn: 1,
        kind: "agent",
        target: JidokaTest.Agents.AISessionAgent,
        label: "AI Session",
        description: "Uses ReAct for Session replies."
      },
      %{
        id: "fixture/session-reply",
        vsn: 1,
        kind: "action",
        target: JidokaTest.Actions.SessionReply,
        label: "Session reply",
        description: "Returns a deterministic reply based on a Session's user messages."
      },
      %{
        id: "fixture/versioned-action",
        vsn: 1,
        kind: "action",
        target: JidokaTest.Actions.VersionedOne,
        label: "Test Action",
        description: "Returns the value and the Action version.",
        workbench_testable: true
      },
      %{
        id: "fixture/realm-name",
        vsn: 1,
        kind: "atom",
        target: :fixture_workspace,
        label: "Fixture Realm",
        description: nil
      },
      %{
        id: "fixture/memory-lookup",
        vsn: 1,
        kind: "atom",
        target: :lookup,
        label: "Fixture Memory operation",
        description: nil
      },
      %{
        id: "fixture/chat-adapter",
        vsn: 1,
        kind: "atom",
        target: JidokaTest.DefinitionChatAdapter,
        label: "Fixture chat adapter",
        description: nil
      },
      %{
        id: "fixture/chat-connection",
        vsn: 1,
        kind: "atom",
        target: :fixture_connection,
        label: "Fixture chat connection",
        description: nil
      }
    ] ++ binding_entries
