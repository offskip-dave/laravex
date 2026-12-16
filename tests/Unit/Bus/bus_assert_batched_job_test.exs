defmodule Tests.Unit.Bus.BusAssertBatchedJobTest do
  use ExUnit.Case, async: false

  defmodule SampleJob do
  end

  setup do
    Laravex.Bus.fake()
    on_exit(fn -> Laravex.Bus.clear() end)
    :ok
  end

  test "assert_batched_job finds jobs recorded in a batch" do
    Laravex.Bus.batch([
      {SampleJob, [%{"status" => "complete"}]},
      {SampleJob, [%{"status" => "failed"}]}
    ])

    assert Laravex.Bus.assert_batched_job(SampleJob, 2)
    assert Laravex.Bus.assert_batched_job(SampleJob, %{"status" => "complete"})
    refute Laravex.Bus.assert_batched_job(SampleJob, %{"status" => "cancelled"})
  end
end
