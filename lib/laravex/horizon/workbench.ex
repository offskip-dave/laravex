defmodule Laravex.Horizon.Workbench do
  @moduledoc "Snapshot API for the Horizon dashboard."

  def overview do
    metrics = Laravex.Horizon.Metrics.snapshot()
    failed = safe_failed()

    Map.merge(metrics, %{
      failed_jobs: Enum.take(failed, 25),
      failed_count: length(failed),
      supervisors: supervisors(),
      queues: queues()
    })
  end

  def failed_jobs, do: safe_failed()

  def retry_failed(id) do
    Laravex.Queue.Worker.retry_failed(id)
  end

  def delete_failed(id) do
    Laravex.Queue.Worker.forget_failed(id)
  end

  def flush_failed do
    Laravex.Queue.Worker.flush_failed()
  end

  def supervisors do
    case Process.whereis(Laravex.Horizon.Supervisor) do
      nil ->
        []

      _pid ->
        [
          %{
            name: "default",
            status: if(Laravex.Horizon.Metrics.paused?(), do: "paused", else: "running"),
            processes: 1,
            queues: queues()
          }
        ]
    end
  end

  def queues do
    cfg = Laravex.Config.Repository.get("horizon.defaults") || %{}
    List.wrap(Map.get(cfg, "queue") || Map.get(cfg, :queue) || ["default"])
  end

  def auth?(request) do
    callback = Laravex.Config.Repository.get("horizon.auth")

    cond do
      is_function(callback, 1) ->
        !!callback.(request)

      truthy?(Laravex.Config.Repository.get("horizon.auth_local_only", true)) ->
        # Dev default: allow when APP_ENV is local/testing or user is authenticated
        env =
          to_string(
            Laravex.Config.Repository.get("app.env") || System.get_env("APP_ENV") || "local"
          )

        env in ["local", "testing", "test"] or
          not is_nil(Laravex.Auth.Guard.user(request))

      true ->
        not is_nil(Laravex.Auth.Guard.user(request))
    end
  end

  defp safe_failed do
    try do
      Laravex.Queue.Worker.failed_jobs()
    rescue
      _ -> []
    catch
      _, _ -> []
    end
  end

  defp truthy?(v) when v in [true, 1, "1", "true", "TRUE", "on", "yes"], do: true
  defp truthy?(_), do: false
end
