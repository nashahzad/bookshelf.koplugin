-- Manage the direct subfolders of the library and set Home shortcuts.
local _ = require("lib/bookshelf_i18n").gettext

local Manager = {}
local key = "reading_room_shortcuts"
local limit = 3

local function homePath()
    local home = require("lib/bookshelf_home_dir").get()
    if home and home:sub(1, 1) == "/" then
        return require("lib/bookshelf_file_ops").normDir(home)
    end
end

local function reserved(name)
    name = name:lower()
    return name == "inbox" or name == "web novels"
end

local function safeName(name)
    return name ~= "" and name:sub(1, 1) ~= "." and name:sub(-4):lower() ~= ".sdr"
        and not name:find("[/\\%c]")
end

local function directFolder(path, home)
    local FileOps = require("lib/bookshelf_file_ops")
    local lfs = require("libs/libkoreader-lfs")
    if type(path) ~= "string" or path == home or FileOps.parentDir(path) ~= home then return false end
    local name = FileOps.basename(path)
    return name and safeName(name) and path == FileOps.joinDir(home, name)
        and lfs.symlinkattributes and lfs.symlinkattributes(path, "mode") == "directory"
end

local function validDestination(path, home)
    if path == home then return true end
    local FileOps = require("lib/bookshelf_file_ops")
    local prefix = FileOps.joinDir(home, "")
    if path:sub(1, #prefix) ~= prefix then return false end
    local dir = home
    for part in path:sub(#prefix + 1):gmatch("[^/]+") do
        if dir == home and reserved(part) then return false end
        local child = FileOps.joinDir(dir, part)
        if not directFolder(child, dir) then return false end
        dir = child
    end
    return dir == path
end

function Manager.resolveShortcuts(saved, home)
    -- nil lets Home use recent folders. An empty saved list is manual.
    if type(saved) ~= "table" then return nil end
    local folders, seen = {}, {}
    if not home then return folders end
    for _, path in ipairs(saved) do
        if not seen[path] and directFolder(path, home)
                and require("lib/bookshelf_file_ops").basename(path):lower() ~= "inbox" then
            folders[#folders + 1], seen[path] = path, true
            if #folders == limit then break end
        end
    end
    return folders
end

local function notify(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
        text = text, timeout = 3,
    })
end

local function refresh(bw)
    if bw then
        bw:_rebuild()
        require("ui/uimanager"):setDirty(bw, "ui")
    end
end

function Manager.create(bw, callback)
    local home = homePath()
    if not home then return notify(_("Set a home folder in KOReader first.")) end
    local UIManager = require("ui/uimanager")
    local input
    input = require("ui/widget/inputdialog"):new{
        title = _("Create folder in home folder"),
        input = "",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(input) end },
            { text = _("Create"), is_enter_default = true, callback = function()
                local name = input:getInputText():match("^%s*(.-)%s*$")
                if not safeName(name) or name:lower() == "inbox" then
                    return notify(_("Invalid or reserved folder name."))
                end
                local path, err = require("lib/bookshelf_file_ops").createFolder(home, name)
                if not path then
                    return notify(err == "exists" and _("A folder with that name already exists.")
                        or _("Failed to create folder."))
                end
                UIManager:close(input)
                require("lib/bookshelf_book_repository").invalidateWalkCache()
                if callback then callback(path) else refresh(bw) end
            end },
        }},
    }
    UIManager:show(input)
    input:onShowKeyboard()
end

local function menu(title, actions)
    local UIManager = require("ui/uimanager")
    local dialog
    local rows = {}
    for _, action in ipairs(actions) do
        rows[#rows + 1] = {{
            text = action.text,
            callback = function()
                UIManager:close(dialog)
                action.callback()
            end,
        }}
    end
    rows[#rows + 1] = {{ text = _("Close"), callback = function() UIManager:close(dialog) end }}
    dialog = require("ui/widget/buttondialog"):new{ title = title, buttons = rows }
    UIManager:show(dialog)
end

local function pickFolder(home, title, include, callback)
    local FileOps = require("lib/bookshelf_file_ops")
    local lfs = require("libs/libkoreader-lfs")
    local UIManager = require("ui/uimanager")
    local choices = {}
    local ok, iter, state = pcall(lfs.dir, home)
    if ok and iter then
        for name in iter, state do
            local path = FileOps.joinDir(home, name)
            if safeName(name) and include(name, path) and directFolder(path, home) then
                choices[#choices + 1] = { label = name, value = path }
            end
        end
    end
    if #choices == 0 then return notify(_("No folders available.")) end
    table.sort(choices, function(a, b)
        local left, right = a.label:lower(), b.label:lower()
        if left ~= right then return left < right end
        return a.label < b.label
    end)
    local modal
    modal = require("lib/bookshelf_library_modal"):new{
        config = {
            title = title,
            grid_cols = 2,
            cells_per_page = function() return 8 end,
            item_count = function() return #choices end,
            item_at = function(i) return choices[i] end,
            cell_renderer = function(item, dimen)
                return require("lib/bookshelf_picker_cell").render(item, dimen)
            end,
            on_cell_tap = function(item)
                UIManager:close(modal)
                if directFolder(item.value, home) then callback(item.value) end
            end,
            footer_actions = {{ label = _("Close"), on_tap = function() UIManager:close(modal) end }},
        },
    }
    UIManager:show(modal)
end

local function arrange(bw, home)
    local FileOps = require("lib/bookshelf_file_ops")
    local Settings = require("lib/bookshelf_settings_store")
    local pinned = Manager.resolveShortcuts(Settings.read(key), home) or {}
    local function save()
        Settings.save(key, pinned)
        refresh(bw)
        arrange(bw, home)
    end
    local actions = {}
    for i, path in ipairs(pinned) do
        actions[#actions + 1] = {
            text = string.format(_("%d. %s"), i, FileOps.basename(path)),
            callback = function()
                local edits = {}
                local function shift(to)
                    pinned[i], pinned[to] = pinned[to], pinned[i]
                    save()
                end
                if i > 1 then
                    edits[#edits + 1] = { text = _("Move up"), callback = function() shift(i - 1) end }
                end
                if i < #pinned then
                    edits[#edits + 1] = { text = _("Move down"), callback = function() shift(i + 1) end }
                end
                edits[#edits + 1] = { text = _("Unpin"), callback = function()
                    table.remove(pinned, i)
                    save()
                end }
                menu(FileOps.basename(path), edits)
            end,
        }
    end
    if #pinned < limit then
        actions[#actions + 1] = { text = _("Pin folder"), callback = function()
            pickFolder(home, _("Pin folder"), function(name, path)
                if name:lower() == "inbox" then return false end
                for _, selected in ipairs(pinned) do
                    if selected == path then return false end
                end
                return true
            end, function(path)
                pinned[#pinned + 1] = path
                save()
            end)
        end }
    end
    actions[#actions + 1] = { text = _("Use recent folders"), callback = function()
        Settings.delete(key)
        refresh(bw)
    end }
    menu(_("Arrange Home shortcuts"), actions)
end

function Manager.show(bw)
    local home = homePath()
    if not home then return notify(_("Set a home folder in KOReader first.")) end
    local FileOps = require("lib/bookshelf_file_ops")
    local function choose(title, action)
        pickFolder(home, title, function(name) return not reserved(name) end, function(path)
            local MoveFlow = require("lib/bookshelf_move_flow")
            MoveFlow[action]{
                bw = bw,
                folder_path = path,
                managed_destinations = function(dir)
                    return dir ~= home and validDestination(dir, home)
                end,
                can_change = function(new_path)
                    if not directFolder(path, home) then return false end
                    local name = FileOps.basename(new_path)
                    return name and safeName(name) and not reserved(name)
                        and validDestination(FileOps.parentDir(new_path), home)
                end,
                on_changed = function(new_path)
                    local Settings = require("lib/bookshelf_settings_store")
                    local saved = Settings.read(key)
                    if type(saved) ~= "table" then return end
                    local updated, changed = {}, false
                    for _, pinned in ipairs(saved) do
                        if pinned ~= path then
                            updated[#updated + 1] = pinned
                        else
                            changed = true
                            if directFolder(new_path, home) then updated[#updated + 1] = new_path end
                        end
                    end
                    if changed then Settings.save(key, updated) end
                end,
            }
        end)
    end
    menu(_("Manage folders"), {
        { text = _("Create folder"), callback = function() Manager.create(bw) end },
        { text = _("Rename folder"), callback = function() choose(_("Rename folder"), "renameFolder") end },
        { text = _("Move folder"), callback = function() choose(_("Move folder"), "moveFolder") end },
        { text = _("Arrange Home shortcuts"), callback = function() arrange(bw, home) end },
    })
end

return Manager
