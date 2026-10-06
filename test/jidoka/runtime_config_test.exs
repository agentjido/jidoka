defmodule Jidoka.RuntimeConfigTest do
  use ExUnit.Case, async: true

  test "the compiled artifact exposes one matching release name" do
    expected_release =
      Map.fetch!(%{server: :jidoka_server, desktop: :jidoka_desktop}, Jidoka.Storage.target())

    assert Jidoka.Storage.release() == expected_release
    assert Jidoka.Storage.config_target().mix_target in [:host, Jidoka.Storage.target()]
  end
end
