defmodule Laravex.Horizon.WorkerLoop do
  @moduledoc false
  use GenServer

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_), do: {:ok, %{}, {:continue, :tick}}

  @impl true
  def handle_continue(:tick, state) do
    schedule()
    {:noreply, state}
  end

  @impl true
  def handle_info(:tick, state) do
    unless Laravex.Horizon.Metrics.paused?() do
      try do
        Laravex.Queue.Worker.work(once: true)
      rescue
        _ -> :ok
      catch
        _, _ -> :ok
      end
    end

    schedule()
    {:noreply, state}
  end

  defp schedule, do: Process.send_after(self(), :tick, 250)
end
