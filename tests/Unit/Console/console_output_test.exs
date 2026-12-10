defmodule Tests.Unit.Console.ConsoleOutputTest do
  use ExUnit.Case, async: true

  alias Laravex.Console.Output

  test "display width counts wide glyphs as two columns" do
    assert Output.display_width("abc") == 3
    assert Output.display_width("ユーザー") == 8
  end
end
