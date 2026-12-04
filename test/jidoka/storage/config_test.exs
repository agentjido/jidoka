defmodule Jidoka.Storage.ConfigTest do
  use ExUnit.Case, async: true

  @moduletag :unit

  test "the compiled artifact exposes one storage target" do
    assert Jidoka.Storage.target() in [:desktop, :server]
  end
end
