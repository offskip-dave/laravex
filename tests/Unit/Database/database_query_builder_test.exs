defmodule Tests.Unit.Database.DatabaseQueryBuilderTest do
  use ExUnit.Case, async: true

  alias Laravex.Database.Query

  test "lock_for_no_key_update sets lock and compiles SQL" do
    q = Query.table("users") |> Query.lock_for_no_key_update()
    assert q.lock == :no_key_update

    sql = Query.to_sql(q)
    assert sql =~ "FOR UPDATE" or sql =~ "FOR NO KEY UPDATE"
  end

  test "lock_for_update and shared_lock set lock modes" do
    assert Query.table("users") |> Query.lock_for_update() |> Map.get(:lock) == :update
    assert Query.table("users") |> Query.shared_lock() |> Map.get(:lock) == :shared
  end
end
