defmodule Jidoka.Release do
  use Boundary,
    deps: [Jidoka.{Agents, Migrator, Storage}]

  @moduledoc "Commands that run from a packaged Jidoka release without Mix."

  alias Jidoka.Release.{Audit, Migrator}

  @desktop? Application.compile_env(:jidoka, [:storage, :target], :server) == :desktop

  @doc "Checks that the selected schema is current."
  @spec check_schema(keyword()) :: :ok | {:error, term()}
  def check_schema(opts \\ []), do: Migrator.schema_check(opts)

  @doc "Returns a redacted, read-only storage audit."
  @spec audit_report() :: {:ok, map()} | {:error, term()}
  def audit_report, do: Audit.run()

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
        IO.puts(Jason.encode!(%{status: "current", target: Jidoka.Storage.target()}))
        :ok

      {:error, reason} ->
        raise "Jidoka schema is not current: #{inspect(reason)}"
    end
  end

  @doc "Creates one validated Desktop backup."
  if @desktop? do
    alias Jidoka.Release.Backup

    @spec backup() :: :ok
    def backup do
      result =
        case Ecto.Migrator.with_repo(Jidoka.Storage.repo(), fn repo ->
               Backup.create(repo: repo)
             end) do
          {:ok, result, _apps} -> result
          {:error, _reason} -> {:error, :repo_start}
        end

      case result do
        {:ok, manifest} ->
          IO.puts(Jason.encode!(manifest))
          :ok

        {:error, reason} ->
          raise "Jidoka backup failed: #{inspect(reason)}"
      end
    end
  else
    @spec backup() :: no_return()
    def backup, do: raise("command requires the Desktop artifact")
  end

  @doc "Restores one validated Desktop backup while Jidoka is stopped."
  if @desktop? do
    alias Jidoka.Release.Backup

    @spec restore(Path.t()) :: :ok
    def restore(path) when is_binary(path) do
      case Backup.restore(path) do
        {:ok, manifest} ->
          IO.puts(Jason.encode!(manifest))
          :ok

        {:error, reason} ->
          raise "Jidoka restore failed: #{inspect(reason)}"
      end
    end
  else
    @spec restore(Path.t()) :: no_return()
    def restore(path) when is_binary(path), do: raise("command requires the Desktop artifact")
  end

  @doc "Prints a redacted, read-only storage evidence manifest."
  def audit do
    case Ecto.Migrator.with_repo(Jidoka.Storage.repo(), fn _repo -> Audit.run() end) do
      {:ok, {:ok, manifest}, _apps} ->
        IO.puts(Jason.encode!(manifest))
        :ok

      {:ok, {:error, reason}, _apps} ->
        raise "Jidoka audit failed: #{inspect(reason)}"

      {:error, _reason} ->
        raise "Jidoka audit failed: repo_start"
    end
  end
end
