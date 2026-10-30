defmodule Jidoka.Repo do
  @moduledoc "Infrastructure boundary for the compile-selected Ecto Repo."

  use Boundary,
    deps: [],
    exports: [Postgres, Sqlite]
end
