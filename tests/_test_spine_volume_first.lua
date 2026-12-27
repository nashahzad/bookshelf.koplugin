local t = dofile("tests/_helpers.lua").runner()
local volume = require("lib/bookshelf_room_titles").volumeFirst
t.test("Volume is visible even on a clipped spine", function()
    assert(volume("Example, Vol. 10: Subtitle") == "Vol. 10  /  Example: Subtitle")
    assert(volume("Example Series Volume 2.5") == "Vol. 2.5  /  Example Series")
    assert(volume("Test:ABC, Vol. 03") == "Vol. 03  /  Test:ABC")
end)
t.test("Preserve other numbers, ranges and leading labels", function()
    for _, s in ipairs({"Author (904)", "Vol. 4", "Story Vol. 1-3", "A Volume 7B", "Test:ABC"}) do
        assert(volume(s) == s)
    end
end)
t.done()
