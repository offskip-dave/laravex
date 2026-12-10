defmodule Laravex.Horizon.Supervisor do
  @moduledoc "OTP supervisor for Horizon workers (Laravel Horizon master stand-in)."

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    children = [
      Laravex.Horizon.Metrics,
      Laravex.Horizon.WorkerLoop
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
