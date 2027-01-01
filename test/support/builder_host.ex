defmodule JidokaTest.BuilderHost do
  @moduledoc false

  @model "openai:gpt-5-mini"

  def agents, do: [{"builder-workspace", JidokaTest.Agents.BuilderWorkspaceAgent}]
  def model, do: @model

  @doc "Starts a host beside the built-in Builder template and gives it a model."
  def start! do
    enable!()
    ExUnit.Callbacks.start_supervised!({Jidoka.Agents.Declarations, {__MODULE__, :fixture}})
    {:ok, %{definition_version: 1}} = Jidoka.configure_template_model("builder", @model, :low)
    ExUnit.Callbacks.start_supervised!(Jidoka.Runtime.reviews_child())
    Enum.each(Jidoka.Agents.runtime_children(), &ExUnit.Callbacks.start_supervised!/1)
    ExUnit.Callbacks.start_supervised!(Jidoka.Jido)
  end

  @doc """
  Configures a stand-in for the container. It sends each request to the
  calling test as `{:guest_run, request}` and answers with `result`.
  """
  def configure_guest!(result, checks \\ %{}) do
    previous = Application.get_env(:jidoka, :builder_guest)
    runner = {JidokaTest.BuilderRunner, %{test: self(), result: result}}
    Application.put_env(:jidoka, :builder_guest, runner: runner, checks: checks)

    ExUnit.Callbacks.on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, :builder_guest, previous),
        else: Application.delete_env(:jidoka, :builder_guest)
    end)
  end

  @doc "Creates a Realm that holds the given files and returns its ID."
  def create_realm!(files) do
    id = "realm-#{Ecto.UUID.generate()}"
    root = Path.expand(Path.join([Application.fetch_env!(:jidoka, :data_root), "realms", id]))
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(root) end)

    {:ok, _realm} = Jidoka.create_realm(id)

    for {path, content} <- files do
      file = Path.join(root, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, content)
    end

    id
  end

  @doc "Reads a file straight from a Realm's folder."
  def file(realm, path) do
    root = Path.expand(Path.join([Application.fetch_env!(:jidoka, :data_root), "realms", realm]))
    File.read!(Path.join(root, path))
  end

  @doc "Overwrites a file in a Realm's folder, as another writer would."
  def overwrite!(realm, path, content) do
    root = Path.expand(Path.join([Application.fetch_env!(:jidoka, :data_root), "realms", realm]))
    File.write!(Path.join(root, path), content)
  end

  def enable! do
    put_env!(:builtin_templates, ["builder"])
    put_env!(:decision_policy, Jidoka.Runtime.ReviewPolicy)
  end

  defp put_env!(key, value) do
    previous = Application.get_env(:jidoka, key)
    Application.put_env(:jidoka, key, value)

    ExUnit.Callbacks.on_exit(fn ->
      if previous,
        do: Application.put_env(:jidoka, key, previous),
        else: Application.delete_env(:jidoka, key)
    end)
  end
end
