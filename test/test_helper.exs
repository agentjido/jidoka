for dependency <- [:mimic, :req_llm] do
  {:ok, _} = Application.ensure_all_started(dependency)
end

# Jido Catalog discovery loads every application module one at a time, and
# tests wait on the code server while it does. Loading them in parallel first
# takes a fraction of that time. Modules that cannot load are skipped here.
:code.ensure_modules_loaded(
  for {application, _description, _version} <- Application.loaded_applications(),
      module <- Application.spec(application, :modules) || [],
      not :erlang.module_loaded(module),
      do: module
)

# Register mocks before tests load in parallel so coverage can restore the original modules.
for dependency <- [
      Arbor.ACP.Agent,
      Arbor.MCP.HttpPlug,
      Ash,
      AshAuthentication.Jwt,
      AshAuthentication.Phoenix.StrategyRouter,
      AshAuthentication.Plug.Helpers,
      AshAuthentication.Strategy,
      AshAuthentication.Strategy.MagicLink,
      AshAuthentication.TokenResource.Actions,
      Ecto.Adapters.SQL,
      Ecto.Migrator,
      ExAws,
      Exqlite.Sqlite3,
      Jido,
      Jido.AgentServer,
      Jido.Persistence,
      Jido.Persistence.Store,
      Jido.Realm.Host,
      Jidoka,
      Jidoka.Accounts,
      Jidoka.Agents,
      Jidoka.Agents.Catalog,
      Jidoka.Authentication,
      Jidoka.Chat,
      Jidoka.Chat.Rooms,
      Jidoka.Chat.Store,
      Jidoka.Inference,
      Jidoka.Mailer,
      Jidoka.Onboarding,
      Jidoka.Realm,
      Jidoka.Release,
      Jidoka.Release.Backup,
      Jidoka.Release.Schema,
      Jidoka.Repo.Sqlite,
      Jidoka.Repo.Postgres,
      Jidoka.Runtime,
      Jidoka.Runtime.SessionStore,
      Jidoka.Settings,
      Jidoka.Storage,
      Jidoka.Storage.ObjectStore.Backend.VFS,
      Jidoka.Storage.TurnHistory.Postgres,
      Jidoka.System,
      JidokaLink,
      JidokaLink.BrowserAuth,
      JidokaWeb.Endpoint,
      LLMDB,
      Phoenix.PubSub,
      :public_key,
      ReqLLM,
      WebSockex
    ] do
  Mimic.copy(dependency)
end

if Jidoka.Storage.target() == :desktop do
  Mimic.copy(Jidoka.Storage.TurnHistory.SQLite)
end

ExUnit.start(capture_log: true)

if Process.whereis(Jidoka.ApplicationSupervisor) do
  repo = Jidoka.Storage.repo()
  repo_config = Application.get_env(:jidoka, repo, [])

  if Process.whereis(repo) && repo_config[:pool] == Ecto.Adapters.SQL.Sandbox do
    Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
  end
end
