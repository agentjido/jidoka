defmodule Jidoka.Workspaces do
  use Boundary,
    deps: [Jidoka.Storage],
    exports: [Handle]

  @moduledoc """
  Owns the Jidoka integration with Jido Workspace.

  Callers select a policy, but storage adapter selection stays in
  `Jidoka.Storage.Filesystems`.
  """

  alias Jidoka.Storage.Filesystems
  alias Jidoka.Workspaces.Handle

  @type result(value) :: {:ok, value} | {:error, term()}

  @spec open(String.t(), keyword()) :: result(Handle.t())
  def open(id, opts \\ [])

  def open(id, opts) when is_binary(id) and is_list(opts) do
    with :ok <- validate_open_options(opts),
         {:ok, storage_opts} <- Filesystems.workspace_options(),
         workspace_opts <-
           storage_opts
           |> Keyword.merge(Keyword.take(opts, [:owner, :policy, :session_opts, :start_session]))
           |> Keyword.put(:id, id)
           |> Keyword.put_new(:policy, :workspace_write),
         {:ok, resource} <- Jido.Workspace.open(workspace_opts) do
      {:ok, %Handle{id: id, resource: resource}}
    end
  end

  def open(_id, _opts), do: {:error, :invalid_input}

  @spec info(Handle.t()) :: result(Jido.Workspace.Info.t())
  def info(%Handle{resource: resource}), do: Jido.Workspace.info(resource)

  @spec read(Handle.t(), String.t()) :: result(binary())
  def read(%Handle{resource: resource}, path), do: Jido.Workspace.read(resource, path)

  @spec write(Handle.t(), String.t(), iodata()) :: :ok | {:error, term()}
  def write(%Handle{resource: resource}, path, content),
    do: Jido.Workspace.write(resource, path, content)

  @spec mkdir(Handle.t(), String.t()) :: :ok | {:error, term()}
  def mkdir(%Handle{resource: resource}, path), do: Jido.Workspace.mkdir(resource, path)

  @spec delete(Handle.t(), String.t()) :: :ok | {:error, term()}
  def delete(%Handle{resource: resource}, path), do: Jido.Workspace.delete(resource, path)

  @spec list(Handle.t(), String.t()) :: result([Jido.Workspace.Entry.t()])
  def list(%Handle{resource: resource}, path \\ "/"), do: Jido.Workspace.list(resource, path)

  @doc false
  @spec capture(Handle.t()) ::
          {:ok, Jido.VFS.Capture.t(), term()} | {:error, Jido.Workspace.Error.t()}
  def capture(%Handle{resource: resource}), do: Jido.Workspace.capture(resource)

  @spec run(Handle.t(), String.t(), keyword()) :: result(Jido.Workspace.Execution.t())
  def run(%Handle{resource: resource}, command, opts \\ []),
    do: Jido.Workspace.run(resource, command, opts)

  @spec close(Handle.t()) :: :ok | {:error, term()}
  def close(%Handle{resource: resource}), do: Jido.Workspace.close(resource)

  defp validate_open_options(opts) do
    if Keyword.keyword?(opts) and
         Keyword.keys(opts) -- [:owner, :policy, :session_opts, :start_session] == [] do
      :ok
    else
      {:error, :invalid_input}
    end
  end
end
