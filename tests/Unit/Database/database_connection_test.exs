defmodule Tests.Unit.Database.DatabaseConnectionTest do
  use ExUnit.Case, async: true

  alias Laravex.Database.Connection

  setup do
    Connection.forget_record_modification_state()
    on_exit(fn -> Connection.forget_record_modification_state() end)
    :ok
  end

  test "without_affecting_stickiness restores the modification flag" do
    refute Connection.has_modified_records?()

    Connection.without_affecting_stickiness(fn ->
      Connection.records_have_been_modified(true)
      assert Connection.has_modified_records?()
    end)

    refute Connection.has_modified_records?()
  end

  test "using_read_pdo clears sticky flag for the callback" do
    Connection.records_have_been_modified(true)

    Connection.using_read_pdo(fn ->
      refute Connection.has_modified_records?()
    end)

    assert Connection.has_modified_records?()
  end

  test "when_transaction_runs_longer_than fires when duration exceeds threshold" do
    Process.put(:laravex_tx_longer, [])
    Process.put(:laravex_transaction_longer_than, [])

    assert :ok =
             Connection.when_transaction_runs_longer_than(5, fn _conn, event, duration ->
               Process.put(:laravex_tx_longer, [
                 {event, duration} | Process.get(:laravex_tx_longer)
               ])
             end)

    Process.put(:laravex_transaction_level, 1)
    Process.put(:laravex_transaction_started_at, System.monotonic_time(:millisecond) - 25)
    Connection.notify_transaction_duration(:committed)

    assert [{:committed, duration} | _] = Process.get(:laravex_tx_longer)
    assert duration > 5
  end
end
