defmodule JidokaTest.AshData do
  @moduledoc false

  alias Jidoka.Actors.{Actor, ActorEvent, Domain}

  def actor(id) do
    Ash.get!(Actor, id, domain: Domain, authorize?: false, not_found_error?: false)
  end

  def actors do
    Actor
    |> Ash.Query.sort(:id)
    |> Ash.read!(domain: Domain, authorize?: false)
  end

  def events do
    ActorEvent
    |> Ash.Query.sort([:subject_id, :subject_version, :id])
    |> Ash.read!(domain: Domain, authorize?: false)
  end

  def count(resource) when resource in [Actor, ActorEvent] do
    Ash.count!(resource, domain: Domain, authorize?: false)
  end

  def delete_actors! do
    actors = actors()
    Enum.each(actors, &Ash.destroy!(&1, domain: Domain, authorize?: false))
    length(actors)
  end

  def create_event!(attrs) do
    ActorEvent
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create!(domain: Domain, authorize?: false)
  end
end
