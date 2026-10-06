defmodule Jidoka.RuntimeConfigTest do
  use ExUnit.Case, async: true

  test "the compiled artifact exposes one matching release name" do
    expected_release =
      Map.fetch!(%{server: :jidoka_server, desktop: :jidoka_desktop}, Jidoka.Data.target())

    assert Jidoka.Data.release() == expected_release
    assert Jidoka.Data.config_target().mix_target in [:host, Jidoka.Data.target()]
  end
end
