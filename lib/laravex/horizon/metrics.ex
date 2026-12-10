defmodule Laravex.Horizon.Metrics do
  @moduledoc "Horizon job metrics (Redis when available, ETS fallback)."

  use GenServer

  @table :laravex_horizon_metrics

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_) do
    ensure_table()
    {:ok, %{paused: false}}
  end

  def ensure_table do
    if :ets.whereis(@table) == :undefined do
      try do
        _ = :ets.new(@table, [:named_table, :public, :set])
        :ok
      rescue
        ArgumentError -> :ok
      end
    else
      :ok
    end
  end

  def enabled? do
    File.exists?(Path.join(Laravex.Foundation.Application.base_path(), "config/horizon.exs")) or
      truthy?(Laravex.Config.Repository.get("horizon.enabled"))
  end

  def paused?, do: GenServer.call(__MODULE__, :paused?)
  def pause, do: GenServer.call(__MODULE__, :pause)
  def continue, do: GenServer.call(__MODULE__, :continue)

  def job_finished(attrs) when is_map(attrs) do
    cond do
      Process.whereis(__MODULE__) ->
        GenServer.cast(__MODULE__, {:job_finished, attrs})

      enabled?() ->
        # Record into ETS even if supervisor is not running (tests / queue:work)
        ensure_table()
        record_finished(attrs)

      true ->
        :ok
    end
  end

  def snapshot do
    if Process.whereis(__MODULE__) do
      GenServer.call(__MODULE__, :snapshot)
    else
      empty_snapshot()
    end
  end

  def recent_jobs(limit \\ 50) do
    ensure_table()

    case :ets.lookup(@table, :recent) do
      [{:recent, list}] -> Enum.take(list, limit)
      _ -> []
    end
  end

  @impl true
  def handle_call(:paused?, _from, state), do: {:reply, state.paused, state}

  def handle_call(:pause, _from, state), do: {:reply, :ok, %{state | paused: true}}
  def handle_call(:continue, _from, state), do: {:reply, :ok, %{state | paused: false}}

  def handle_call(:snapshot, _from, state) do
    ensure_table()
    completed = counter(:completed)
    failed = counter(:failed)
    throughput = counter(:throughput_minute)

    snap = %{
      status: if(state.paused, do: "paused", else: "running"),
      jobs_per_minute: throughput,
      recent_jobs: recent_jobs(25),
      completed: completed,
      failed: failed,
      processes: length(Process.list()),
      wait_time_ms: avg(:wait_ms),
      runtime_ms: avg(:runtime_ms)
    }

    {:reply, snap, state}
  end

  @impl true
  def handle_cast({:job_finished, attrs}, state) do
    record_finished(attrs)
    {:noreply, state}
  end

  defp record_finished(attrs) do
    ensure_table()
    status = Map.get(attrs, :status) || Map.get(attrs, "status") || :ok
    bump(:throughput_minute)
    bump(if(status in [:failed, "failed"], do: :failed, else: :completed))

    if wait = Map.get(attrs, :wait_ms), do: push_avg(:wait_ms, wait)
    if runtime = Map.get(attrs, :runtime_ms), do: push_avg(:runtime_ms, runtime)

    job = %{
      id: Map.get(attrs, :id) || Map.get(attrs, "id"),
      name: Map.get(attrs, :name) || Map.get(attrs, "name"),
      queue: Map.get(attrs, :queue) || Map.get(attrs, "queue") || "default",
      status: status,
      runtime_ms: Map.get(attrs, :runtime_ms),
      at: DateTime.utc_now() |> DateTime.to_iso8601()
    }

    recent =
      case :ets.lookup(@table, :recent) do
        [{:recent, list}] -> [job | list] |> Enum.take(100)
        _ -> [job]
      end

    :ets.insert(@table, {:recent, recent})
    maybe_redis_record(job)
    :ok
  end

  defp bump(key) do
    n =
      case :ets.lookup(@table, key) do
        [{^key, v}] when is_integer(v) -> v + 1
        _ -> 1
      end

    :ets.insert(@table, {key, n})
  end

  defp counter(key) do
    case :ets.lookup(@table, key) do
      [{^key, v}] when is_integer(v) -> v
      _ -> 0
    end
  end

  defp push_avg(key, value) when is_number(value) do
    {sum, count} =
      case :ets.lookup(@table, {:avg, key}) do
        [{{:avg, ^key}, {s, c}}] -> {s + value, c + 1}
        _ -> {value, 1}
      end

    :ets.insert(@table, {{:avg, key}, {sum, count}})
  end

  defp avg(key) do
    case :ets.lookup(@table, {:avg, key}) do
      [{{:avg, ^key}, {s, c}}] when c > 0 -> div(trunc(s), c)
      _ -> 0
    end
  end

  defp maybe_redis_record(job) do
    try do
      Laravex.Support.RedisClient.lpush(
        "laravex:horizon:recent",
        Laravex.Support.JSON.encode!(job)
      )
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end
  end

  defp empty_snapshot do
    %{
      status: "inactive",
      jobs_per_minute: 0,
      recent_jobs: [],
      completed: 0,
      failed: 0,
      processes: 0,
      wait_time_ms: 0,
      runtime_ms: 0
    }
  end

  defp truthy?(v) when v in [true, 1, "1", "true", "TRUE", "on", "yes"], do: true
  defp truthy?(_), do: false
end
