defmodule Laravex.Reverb do
  @moduledoc """
  First-party Laravel Reverb port — Pusher-protocol WebSocket server on OTP.
  """

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    children = [
      Laravex.Reverb.Hub,
      Laravex.Reverb.Scaler,
      {Laravex.Reverb.Server, opts}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  def start(opts \\ []) do
    case start_link(opts) do
      {:ok, pid} -> {:ok, pid}
      {:error, {:already_started, pid}} -> {:ok, pid}
      other -> other
    end
  end

  def port, do: Laravex.Reverb.Server.port()

  def config, do: Laravex.Broadcasting.PusherAuth.reverb_config()
end
