defmodule Tests.Unit.Database.DatabaseUpsertUpdatedAtTest do
  use ExUnit.Case, async: true

  alias Laravex.Database.Model

  defmodule Timed do
    def timestamps?, do: true
  end

  test "prepare_upsert adds updated_at even when a value equals updated_at" do
    rows = [%{"email" => "a@b.c", "name" => "bar"}]
    update = %{"active" => true, "name" => "updated_at"}

    {prepared_rows, prepared_update} = Model.prepare_upsert(Timed, rows, update)

    assert Map.has_key?(hd(prepared_rows), "updated_at")
    assert Map.has_key?(prepared_update, "updated_at")
    assert prepared_update["name"] == "updated_at"
  end

  test "prepare_upsert keeps an explicit updated_at value" do
    rows = [%{"email" => "a@b.c"}]
    update = [name: true, updated_at: "2020-01-01T00:00:00Z"]
    {_rows, prepared_update} = Model.prepare_upsert(Timed, rows, update)
    assert prepared_update[:updated_at] == "2020-01-01T00:00:00Z"
  end
end
