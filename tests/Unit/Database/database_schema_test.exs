defmodule Tests.Unit.Database.DatabaseSchemaTest do
  use Laravex.TestCase, async: false

  alias Laravex.Database.Schema

  test "has_table? uses the write connection without changing stickiness" do
    table = "schema_has_table_probe"
    Schema.drop_if_exists(table)
    Schema.create(table, fn t -> Laravex.Database.Blueprint.string(t, "name") end)

    Laravex.Database.Connection.forget_record_modification_state()
    assert Schema.has_table?(table)
    refute Schema.has_table?("schema_has_table_missing")
    refute Laravex.Database.Connection.has_modified_records?()

    Schema.drop_if_exists(table)
  end

  test "sqlite schema dumps drop shadow tables" do
    sql = """
    CREATE TABLE notes (id INTEGER);
    CREATE TABLE notes_fts_data (id INTEGER);
    INSERT INTO notes_fts_data VALUES (1);
    """

    dumped = Schema.strip_sqlite_shadow_tables(sql)
    assert dumped =~ "CREATE TABLE notes"
    refute dumped =~ "notes_fts_data"
  end
end
