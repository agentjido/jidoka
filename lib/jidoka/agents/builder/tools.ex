defmodule Jidoka.Agents.Builder.Tools do
  @moduledoc """
  Lists The Builder's tools and runs each one in the instance's Realm.

  Every tool is a `Jido.Realm.Coding` Action. The wrapper selects the
  instance's Realm, so a model cannot name another one, and checks the
  instance's rules before a tool changes a file.
  """

  alias Jidoka.Agents.Builder.{Rules, Workspace}

  @doc "Returns the tools that read and change files."
  def file_tools,
    do: [__MODULE__.Glob, __MODULE__.Grep, __MODULE__.Read, __MODULE__.Write, __MODULE__.Edit]

  @doc "Returns the tools that run a command in the host's container."
  def guest_tools, do: [__MODULE__.Bash, __MODULE__.RunCheck]

  @doc "Returns every tool, for the trusted catalog."
  def all, do: file_tools() ++ guest_tools()

  @doc """
  Returns the names of the tools that wait for a person before they run.
  The host names each check, so `run_check` does not wait.
  """
  def reviewed, do: ["write", "edit", "bash"]

  @realm "default"

  @doc false
  def run(action, params, context) do
    tool = action.name()

    with {:ok, context, rules} <- workspace(tool, context),
         :ok <- Rules.check(rules, tool, params[:path]) do
      if tool == "write", do: make_parents(params.path, context)
      action.run(Map.put(params, :realm, @realm), context)
    else
      {:error, reason} ->
        {:error,
         Jido.Error.execution_error("#{tool} was refused: #{inspect(reason)}",
           details: %{reason: reason, path: params[:path]}
         )}
    end
  end

  defp workspace(tool, context) when tool in ["bash", "run_check"],
    do: Workspace.guest_context(context)

  defp workspace(_tool, context), do: Workspace.context(context)

  # The Realm creates a file only in a folder that exists. A failure here
  # is left for the write to report.
  defp make_parents(path, context) do
    path
    |> Path.split()
    |> Enum.drop(-1)
    |> Enum.scan(&Path.join(&2, &1))
    |> Enum.each(&Jido.Realm.file(context, @realm, :mkdir, &1))
  end
end
