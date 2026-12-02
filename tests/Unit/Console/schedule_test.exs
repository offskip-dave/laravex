defmodule Tests.Unit.Console.ScheduleTest do
  use ExUnit.Case, async: true

  alias Laravex.Console.Schedule

  test "when_task_runs_longer_than registers a hook" do
    Schedule.reset()
    assert :ok = Schedule.when_task_runs_longer_than(0.0001, fn _opts, _runtime -> :ok end)
  end
end
