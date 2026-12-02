defmodule Tests.Unit.Filesystem.StorageTest do
  use ExUnit.Case, async: true

  alias Laravex.Filesystem.Storage

  test "exports copy_to_disk and move_to_disk" do
    {:module, _} = Code.ensure_loaded(Storage)
    funs = Storage.__info__(:functions)
    assert {:copy_to_disk, 4} in funs
    assert {:move_to_disk, 4} in funs
  end
end
