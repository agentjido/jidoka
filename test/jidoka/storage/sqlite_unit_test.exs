defmodule Jidoka.Storage.SqliteUnitTest do
  use ExUnit.Case, async: true

  import Ecto.Query

  alias Jidoka.Repo.Sqlite

  @moduletag :unit

  test "preserves join conditions and parameters inside a membership check" do
    key = "agent:helper"

    shared =
      from room in "jidoka_chat_rooms",
        join: member in "jidoka_chat_memberships",
        on: member.room_id == room.id and member.principal_key == ^key,
        where: room.id == parent_as(:membership).room_id,
        select: 1

    query = from m in "jidoka_chat_memberships", as: :membership, where: exists(shared)
    assert {prepared, [timeout: 500]} = Sqlite.prepare_query(:all, query, timeout: 500)
    assert [%{subqueries: [%Ecto.SubQuery{query: nested}]}] = prepared.wheres
    assert nested.wheres == shared.wheres
    assert [%{on: %Ecto.Query.QueryExpr{} = condition}] = nested.joins
    assert condition.expr == hd(shared.joins).on.expr
    assert [{^key, _}] = condition.params
  end

  test "keeps filters on the joined side of a left join" do
    active = from m in "jidoka_chat_memberships", where: m.active, select: %{room_id: m.room_id}

    joined =
      from room in "jidoka_chat_rooms",
        left_join: member in ^active,
        on: member.room_id == room.id

    explicit =
      from room in "jidoka_chat_rooms",
        left_join: member in subquery(active),
        on: member.room_id == room.id

    for query <- [joined, explicit] do
      assert {prepared, []} = Sqlite.prepare_query(:all, query, [])
      assert prepared.wheres == []
      assert [%{qual: :left, source: %Ecto.SubQuery{query: filtered}}] = prepared.joins
      assert filtered.wheres == active.wheres
    end
  end

  test "requires a named check and rejects unknown column options" do
    assert_raise KeyError, fn -> Sqlite.add_checked(:version, :integer, null: false) end

    assert_raise ArgumentError, fn ->
      Sqlite.add_checked(:version, :integer,
        check: %{name: "version_positive", expr: "version > 0"},
        nullable: false
      )
    end
  end
end
