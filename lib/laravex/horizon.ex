defmodule Laravex.Horizon do
  @moduledoc """
  Laravel Horizon–shaped queue monitor and OTP supervisors for Laravex.
  """

  def path do
    to_string(Laravex.Config.Repository.get("horizon.path") || "/horizon")
  end

  def start(opts \\ []) do
    Laravex.Horizon.Supervisor.start_link(opts)
  end

  def status do
    Laravex.Horizon.Workbench.overview()
  end

  def pause, do: Laravex.Horizon.Metrics.pause()
  def continue, do: Laravex.Horizon.Metrics.continue()

  def terminate do
    case Process.whereis(Laravex.Horizon.Supervisor) do
      nil -> :ok
      pid -> Supervisor.stop(pid, :normal)
    end
  end

  def installed? do
    base = Laravex.Foundation.Application.base_path()
    File.exists?(Path.join(base, "config/horizon.exs"))
  end
end
