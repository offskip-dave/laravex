defmodule Tests.Unit.Database.DatabaseSchemaTest do
  use Laravex.TestCase, async: false

  alias Laravex.Database.Schema

  test "has_table? uses the write connection without changing stickiness" do
    Laravex.Database.Connection.forget_record_modification_state()
    assert Schema.has_table?("users")
    refute Laravex.Database.Connection.has_modified_records?()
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
