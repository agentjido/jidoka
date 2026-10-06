ExUnit.start()

repo = Jidoka.Data.repo()

if Process.whereis(repo) do
  Ecto.Adapters.SQL.Sandbox.mode(repo, :manual)
end
