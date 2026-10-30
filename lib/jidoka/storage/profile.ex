defmodule Jidoka.Storage.Profile do
  @moduledoc "The provider profile compiled into this Jidoka artifact."

  alias Jidoka.Storage.{Checkpoints, Database, Filesystems, ObjectStore}

  @storage Application.compile_env!(:jidoka, :storage)

  @enforce_keys [:target, :release, :database, :checkpoints, :object_store, :filesystems]
  defstruct [:target, :release, :database, :checkpoints, :object_store, :filesystems]

  @type t :: %__MODULE__{
          target: :desktop | :server,
          release: atom(),
          database: module(),
          checkpoints: module(),
          object_store: module(),
          filesystems: module()
        }

  @spec current() :: t()
  def current do
    %__MODULE__{
      target: @storage.target,
      release: @storage.release,
      database: Database,
      checkpoints: Checkpoints,
      object_store: ObjectStore,
      filesystems: Filesystems
    }
  end

  @spec target() :: :desktop | :server
  def target, do: @storage.target

  @spec release() :: atom()
  def release, do: @storage.release
end
