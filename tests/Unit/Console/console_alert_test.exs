defmodule Tests.Unit.Console.ConsoleAlertTest do
  use ExUnit.Case, async: true

  alias Laravex.Console.Output

  test "alert box uses display width for wide characters" do
    out =
      ExUnit.CaptureIO.capture_io(fn ->
        Output.alert("ユーザーを同期")
      end)

    lines = out |> String.split("\n") |> Enum.reject(&(&1 == ""))
    [border, message | _] = lines

    assert Output.display_width(Output.strip_tags(border)) ==
             Output.display_width(Output.strip_tags(message))
  end
end
