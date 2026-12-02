defmodule Tests.Unit.Queue.QueueWorkerTest do
  use ExUnit.Case, async: true

  alias Laravex.Queue
  alias Laravex.Queue.Worker

  test "release_using_backoff picks delay for attempt" do
    assert Worker.release_using_backoff("10,30,60", 1) == 10
    assert Worker.release_using_backoff("10,30,60", 2) == 30
    assert Worker.release_using_backoff("10,30,60", 5) == 60
    assert Worker.release_using_backoff(15, 3) == 15
  end

  test "when_job_runs_longer_than fires for slow jobs" do
    called = :ets.new(:queue_longer_flag, [:set, :public])

    Queue.when_job_runs_longer_than(1, fn _job, duration ->
      :ets.insert(called, {:hit, duration})
    end)

    Queue.notify_job_duration(SomeJob, 50)
    assert [{:hit, 50}] = :ets.lookup(called, :hit)
  end

  test "report_using registers a custom exception reporter" do
    Process.put(:reported, nil)
    assert :ok = Queue.report_using(fn e, job -> Process.put(:reported, {e, job}) end)
    Queue.report_exception(%RuntimeError{message: "boom"}, SomeJob)
    assert {%RuntimeError{message: "boom"}, SomeJob} = Process.get(:reported)
  after
    Queue.report_using(nil)
  end
end
