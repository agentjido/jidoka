defmodule Jidoka.Release do
  @moduledoc "Commands that run from a packaged Jidoka release without Mix."

  alias Jidoka.Data.{Audit, DesktopLock, Migrator, SqliteBackup}

  @doc "Runs the selected migration set."
  def migrate do
    result = Migrator.run!()
    IO.puts(Jason.encode!(%{status: "current", result: result}))
    :ok
  end

  @doc "Checks the selected schema without starting the Jidoka application."
  def schema_check do
    case Migrator.schema_check() do
      :ok ->
        IO.puts(Jason.encode!(%{status: "current", target: Jidoka.Data.target()}))
        :ok

      {:error, reason} ->
        raise "Jidoka schema is not current: #{inspect(reason)}"
    end
  end

  @doc "Creates one validated Desktop backup."
  def backup do
    require_desktop!()

    result =
      DesktopLock.with_lock(fn ->
        case Ecto.Migrator.with_repo(Jidoka.SqliteRepo, fn repo ->
               SqliteBackup.create(repo: repo)
             end) do
          {:ok, result, _apps} -> result
          {:error, _reason} -> {:error, :repo_start}
        end
      end)

    case result do
      {:ok, manifest} ->
        IO.puts(Jason.encode!(manifest))
        :ok

      {:error, reason} ->
        raise "Jidoka backup failed: #{inspect(reason)}"
    end
  end

  @doc "Restores one validated Desktop backup while Jidoka is stopped."
  def restore(path) when is_binary(path) do
    require_desktop!()

    case SqliteBackup.restore(path) do
      {:ok, manifest} ->
        IO.puts(Jason.encode!(manifest))
        :ok

      {:error, reason} ->
        raise "Jidoka restore failed: #{inspect(reason)}"
    end
  end

  @doc "Prints a redacted, read-only cutover evidence manifest."
  def audit do
    case Ecto.Migrator.with_repo(Jidoka.Data.repo(), fn _repo -> Audit.run() end) do
      {:ok, {:ok, manifest}, _apps} ->
        IO.puts(Jason.encode!(manifest))
        :ok

      {:ok, {:error, reason}, _apps} ->
        raise "Jidoka audit failed: #{inspect(reason)}"

      {:error, _reason} ->
        raise "Jidoka audit failed: repo_start"
    end
  end

  defp require_desktop! do
    target = Application.fetch_env!(:jidoka, :storage).target
    if target != :desktop, do: raise("command requires the Desktop artifact")
  end
end
