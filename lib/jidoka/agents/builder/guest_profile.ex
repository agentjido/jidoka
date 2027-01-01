defmodule Jidoka.Agents.Builder.GuestProfile do
  @moduledoc false
  # What a Realm session must supply before The Builder runs a command in it.

  @behaviour Jido.Realm.Profile

  @impl true
  def requirements do
    %Jido.Realm.Profile{required: [:files, :bash], optional: [:tree, :revisions, :search]}
  end
end
