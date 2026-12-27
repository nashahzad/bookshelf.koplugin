local hooks = require("lib/bookshelf_room_hooks")
local titles = require("lib/bookshelf_room_titles")
local tags = {}
for _, label in ipairs({"#One#Two", "C#", "Translated by Ebook Translator: https://example.org"}) do
    titles.appendGenre(tags, label)
end
assert(table.concat(tags, ",") == "One,Two,C#")
assert(hooks.folderOrder("rr_folders")[1].folder_titles)
assert(hooks.folderOrder("all", {{key="title"}, {key="date"}})[1].key == "date")
assert(hooks.folderOrder("recent") == nil)
local rows = hooks.menuItems({{id="original"}}, "folder", function(s) return s end)
assert(rows[1].id == "original" and rows[2].room == "folders" and rows[3].children[2].room == "backups")
local messages = 0
package.loaded["ui/widget/confirmbox"] = {}
package.loaded["device"] = {}
package.loaded["ui/widget/infomessage"] = {new=function(_, o) return o end}
package.loaded["ui/uimanager"] = {show=function(_, o)
    assert(o.text:find("Reading Room"))
    messages = messages + 1
end}
package.loaded["lib/bookshelf_i18n"] = {gettext=function(s) return s end}
local updater = require("lib/bookshelf_updater")
updater.checkBackground(function() error("Unexpected network check") end)
assert(messages == 0)
updater.check()
updater.install()
updater.installBranch()
updater.installLatestStable()
assert(messages == 4)
print("Reading Room hooks passed")
