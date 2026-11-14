# One-time offline maintenance, not an application entry point.
# Export with the original verified build. Plan/apply with the fixed pinned core.
# Keep the application server stopped and retain a full home backup.
Code.require_file("support/checkpoint_rebuild.exs", __DIR__)
Logger.configure(level: :warning)
Application.put_env(:jidoka, :reconcile_runtime, false)
{:ok, _} = Application.ensure_all_started(:jidoka)

result =
  try do
    case System.argv() do
      ["export", path] -> JidokaCheckpointRebuild.export!(path)
      ["plan", source, plan, core] -> JidokaCheckpointRebuild.plan!(source, plan, core)
      ["apply", plan, digest] -> JidokaCheckpointRebuild.apply!(plan, digest)
      ["verify", plan, digest] -> JidokaCheckpointRebuild.verify!(plan, digest)
      _ -> raise "Use export PATH, plan EXPORT PLAN CORE_SHA, or apply PLAN REVIEW_DIGEST"
    end

    :ok
  rescue
    exception ->
      # A MatchError can contain a private export. Do not print its value.
      IO.puts(:stderr, "Maintenance stopped: #{inspect(exception.__struct__)}")
      IO.puts(:stderr, "If apply started, restore the full home backup before any retry.")
      :error
  after
    Application.stop(:jidoka)
  end

if result == :error, do: System.halt(1)
