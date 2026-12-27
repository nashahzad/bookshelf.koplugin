local day = 86400
local now = 20 * day
local root = "/settings/bookshelf/edition-backups"
local files, prefs = {}, {}
local available = 500
local shown, dialog

local function add(path, mode, bytes, size)
    files[path] = {mode = mode, size = size or #(bytes or ""), modification = now, bytes = bytes}
end

local function children(path)
    local names = {".", ".."}
    for child in pairs(files) do
        if child:sub(1, #path + 1) == path .. "/" then
            local name = child:sub(#path + 2)
            if not name:find("/", 1, true) then names[#names + 1] = name end
        end
    end
    table.sort(names)
    local i = 0
    return function()
        i = i + 1
        return names[i]
    end
end

package.loaded["libs/libkoreader-lfs"] = {
    symlinkattributes = function(path, attr)
        return files[path] and files[path][attr]
    end,
    dir = function(path)
        assert(files[path].mode == "directory")
        return children(path)
    end,
    rmdir = function(path)
        assert(files[path].mode == "directory")
        for name in children(path) do assert(name == "." or name == "..") end
        files[path] = nil
        return true
    end,
}
package.loaded["util"] = {
    readFromFile = function(path) return files[path] and files[path].bytes end,
    writeToFile = function(bytes, path)
        assert(not files[path])
        add(path, "file", bytes)
        return true
    end,
    diskUsage = function(path)
        assert(path == root)
        return available and {available = available}
    end,
}
package.loaded["datastorage"] = {getSettingsDir = function() return "/settings/" end}
package.loaded["lib/bookshelf_i18n"] = {gettext = function(text) return text end}
package.loaded["lib/bookshelf_menu_host"] = {
    show = function(opts) shown = opts; return opts end,
    close = function(host) assert(host == shown) end,
}
package.loaded["ui/uimanager"] = {show = function(_, opts) dialog = opts end}
package.loaded["ui/widget/confirmbox"] = {new = function(_, opts) return opts end}
package.loaded["ui/widget/spinwidget"] = {new = function(_, opts) return opts end}
package.loaded["ffi"] = {new = function() error("statvfs unavailable") end}
package.loaded["ffi/posix_h"] = true
G_reader_settings = {
    readSetting = function(_, key, default)
        if prefs[key] == nil then return default end
        return prefs[key]
    end,
    saveSetting = function(_, key, value) prefs[key] = value end,
}
os.time = function() return math.floor(now) end
os.remove = function(path)
    assert(path:sub(1, #root + 1) == root .. "/")
    assert(files[path].mode == "file")
    files[path] = nil
    return true
end

local backups = require("lib/bookshelf_edition_backups")
local function reset()
    files, prefs = {}, {}
    for _, path in ipairs({"/settings", "/settings/bookshelf", root, "/books", "/books/Fiction"}) do
        add(path, "directory")
    end
end

local function backup(id, book, age, options)
    options = options or {}
    local dir = root .. string.format("/20261226-120000-%08x", id)
    add(dir, "directory")
    add(dir .. "/paths.txt", "file", "Original: /books/Fiction/" .. book
        .. ".epub\nDownload: /books/Inbox/" .. book .. ".epub\n"
        .. (options.legacy and "" or "Managed: 1\n"))
    if not options.missing then add(dir .. "/original.epub.bak", "file", "", options.size or 10) end
    if options.legacy then add("/books/Fiction/" .. book .. ".epub", "file", "", 10) end
    if age then
        local saved = now
        now = now - age
        assert(backups.markComplete(dir, book))
        now = saved
    end
    return dir
end

reset()
local oldest = backup(1, "Duplicates", 2 * day)
local latest = backup(2, "Duplicates", day / 2)
local fresh_old = backup(3, "Fresh", day / 2)
backup(4, "Fresh", day / 4)
local expired = backup(5, "Expired", 8 * day)
local pending = backup(6, "Pending")
local legacy = backup(7, "Legacy", nil, {legacy = true})
local unsafe = backup(8, "Symlink", 8 * day)
add(unsafe .. "/incoming.sdr.bak", "directory")
add(unsafe .. "/incoming.sdr.bak/link", "link")
local unknown = backup(9, "Unknown", 8 * day)
add(unknown .. "/stray", "file")
local missing = backup(10, "Incomplete", nil, {missing = true})
assert(not backups.markComplete(missing))
assert(backups.prune() == 2)
assert(not files[oldest] and not files[expired])
for _, dir in ipairs({latest, fresh_old, pending, legacy, unsafe, unknown, missing}) do
    assert(files[dir])
end
assert(backups.markIncomplete(latest))
assert(backups.markIncomplete(latest))
assert(backups.prune() == 0)

local menu = backups.show()
local legacy_item
for _, row in ipairs(menu.item_table) do
    if row.text:find("Legacy", 1, true) then legacy_item = row end
end
assert(legacy_item and menu.title:match("bytes"))
legacy_item.callback()
assert(files[legacy] and dialog.text:find("Legacy", 1, true))
dialog.ok_callback()
assert(not files[legacy])
shown.item_table[#shown.item_table].callback()
assert(files[fresh_old])
dialog.ok_callback()
assert(not files[fresh_old] and files[pending] and files[unsafe] and files[unknown])

reset()
local size = 600 * 1024 * 1024
local cap_oldest = backup(1, "A", 3 * day, {size = size})
local cap_latest = backup(2, "B", 2 * day, {size = size})
assert(backups.prune() == 1 and not files[cap_oldest] and files[cap_latest])
assert(backups.hasSpace(500) == true and backups.hasSpace(501) == false)
available = nil
assert(backups.hasSpace(1) == nil)

reset()
local first = backup(1, "A", 3 * day)
local second = backup(2, "A", 2 * day)
menu = backups.settings()
menu.item_table[1].callback()
assert(backups.prune() == 0 and files[first])
menu.item_table[1].callback()
menu.item_table[2].callback()
assert(backups.prune() == 0 and files[first])
menu.item_table[3].callback()
dialog.callback({value = 2})
assert(backups.prune() == 2 and not files[first] and not files[second])

reset()
local protected = backup(1, "A", 8 * day)
files["/settings/bookshelf"].mode = "link"
assert(backups.prune() == 0 and files[protected])

print("Edition backup tests passed")
