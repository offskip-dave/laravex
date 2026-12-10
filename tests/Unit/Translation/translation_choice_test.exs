defmodule Tests.Unit.Translation.TranslationChoiceTest do
  use Laravex.TestCase, async: false

  alias Laravex.Translation

  test "choice uses locales from determine_locales_using" do
    Translation.determine_locales_using(fn locales -> locales ++ ["en"] end)
    assert is_binary(Translation.choice("missing.key", 2))
  end
end
