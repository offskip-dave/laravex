defmodule Laravex.Tests.Unit.Horizon.HorizonMetricsTest do
  use ExUnit.Case, async: false

  alias Laravex.Horizon.Metrics
  alias Laravex.Horizon.Workbench

  setup do
    case Process.whereis(Metrics) do
      nil -> {:ok, _} = Metrics.start_link([])
      _ -> :ok
    end

    :ok
  end

  test "records job_finished into snapshot" do
    Metrics.job_finished(%{name: "App.Jobs.Demo", status: :ok, runtime_ms: 12, queue: "default"})
    Process.sleep(20)
    snap = Metrics.snapshot()
    assert snap.completed >= 1
    assert Enum.any?(snap.recent_jobs, fn j -> j.name == "App.Jobs.Demo" end)
  end

  test "pause and continue" do
    assert :ok = Metrics.pause()
    assert Metrics.paused?()
    assert :ok = Metrics.continue()
    refute Metrics.paused?()
  end

  test "workbench overview includes supervisors shape" do
    overview = Workbench.overview()
    assert Map.has_key?(overview, :jobs_per_minute)
    assert is_list(overview.failed_jobs)
  end

  test "auth? allows local env" do
    req = Laravex.Http.Request.capture("GET", "/horizon")
    assert Workbench.auth?(req)
  end
end
