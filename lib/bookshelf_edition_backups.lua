local M = {}
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("lib/bookshelf_i18n").gettext

local DAY = 86400
local MIB = 1024 * 1024
local GIB = 1024 * MIB
local AUTO = "bookshelf_edition_backup_cleanup"
local DAYS = "bookshelf_edition_backup_days"
local LATEST = "bookshelf_edition_backup_latest_only"
local CAP = "bookshelf_edition_backup_limit_mib"
local MARKER = "complete.txt"
local known = {
    ["paths.txt"] = "file",
    [MARKER] = "file",
    ["original.epub.bak"] = "file",
    ["download.epub.bak"] = "file",
    ["metadata.epub.lua.bak"] = "file",
    ["metadata.epub.lua.old.bak"] = "file",
    ["incoming.sdr.bak"] = "directory",
}

local function settingsDir()
    return (require("datastorage"):getSettingsDir():gsub("/+$", ""))
end

local function root()
    return settingsDir() .. "/bookshelf/edition-backups"
end

local function directoryChain(path)
    if not lfs.symlinkattributes or lfs.symlinkattributes(path, "mode") ~= "directory" then
        return false
    end
    local parent = path:match("^(.+)/[^/]+$")
    return not parent or directoryChain(parent)
end

local function isOperation(dir)
    local name = dir:sub(#root() + 2)
    return dir == root() .. "/" .. name
        and name:match("^%d%d%d%d%d%d%d%d%-%d%d%d%d%d%d%-%x%x%x%x%x%x%x%x$")
end

local function paths(dir)
    local path = dir .. "/paths.txt"
    local size = lfs.symlinkattributes(path, "size")
    if lfs.symlinkattributes(path, "mode") ~= "file" or not size or size > 65536 then return end
    local journal = util.readFromFile(path, "rb")
    if not journal then return end
    local kind, dst, src, suffix = journal:match("^([%a]+): ([^\n]+)\nDownload: ([^\n]+)\n(.*)$")
    if (kind ~= "Original" and kind ~= "Destination") or (suffix ~= "" and suffix ~= "Managed: 1\n") then return end
    if dst:find("[%z\r\\]") or src:find("[%z\r\\]") then return end
    local home = src:match("^(.+)/Inbox/[^/]+$")
    if not home or dst:sub(1, #home + 1) ~= home .. "/" then return end
    local folder, title = dst:sub(#home + 2):match("^([^/]+)/([^/]+)$")
    if not folder or folder:sub(1, 1) == "." or folder:lower() == "inbox"
        or not src:lower():match("%.epub$") or not title:lower():match("%.epub$") then return end
    return dst, src, suffix ~= "", kind == "Original" and "original.epub.bak" or "download.epub.bak", title
end

local function collect(path, entries, depth)
    if depth > 32 then return end
    local bytes = 0
    for name in lfs.dir(path) do
        if name ~= "." and name ~= ".." then
            local child = path .. "/" .. name
            local mode = lfs.symlinkattributes(child, "mode")
            if depth == 0 and known[name] ~= mode then return end
            if mode == "directory" then
                local subtree = collect(child, entries, depth + 1)
                if not subtree then return end
                bytes = bytes + subtree
            elseif mode == "file" then
                local size = lfs.symlinkattributes(child, "size")
                if not size then return end
                bytes = bytes + size
            else
                return
            end
            entries[#entries + 1] = {path = child, mode = mode}
        end
    end
    return bytes
end

local function inspect(dir, pending)
    if not isOperation(dir) or not directoryChain(dir) then return end
    local entries = {}
    local size = collect(dir, entries, 0)
    if not size then return end
    local dst, src, managed, payload, title = paths(dir)
    if not dst then return end
    local payload_size = lfs.symlinkattributes(dir .. "/" .. payload, "size")
    if not payload_size or payload_size <= 0 then return end
    local other = payload == "original.epub.bak" and "download.epub.bak" or "original.epub.bak"
    if lfs.symlinkattributes(dir .. "/" .. other, "mode") then return end

    local marker = dir .. "/" .. MARKER
    local marker_size = lfs.symlinkattributes(marker, "size")
    local completed
    if marker_size then
        if not managed or marker_size > 65536 then return end
        local contents = util.readFromFile(marker, "rb") or ""
        local stamp, saved_title = contents:match("^Bookshelf edition backup 1\n(%d+)\n([^\r\n]*)\n$")
        completed = tonumber(stamp)
        if not completed or completed <= 0 or completed > os.time() then return end
        if saved_title ~= "" then title = saved_title end
    elseif managed then
        if not pending then return end
    else
        -- A legacy copy may have been left behind before the swap started.
        local folder = dst:match("^(.+)/[^/]+$")
        if not directoryChain(folder) or lfs.symlinkattributes(dst, "mode") ~= "file"
            or lfs.symlinkattributes(src, "mode") then return end
    end
    local date = completed or lfs.symlinkattributes(dir .. "/paths.txt", "modification")
    if not date then return end
    return {dir = dir, dst = dst, date = date, completed = completed, managed = managed,
        size = size, title = title, entries = entries}
end

local function inspectSafe(dir, pending)
    local ok, backup = pcall(inspect, dir, pending)
    if ok then return backup end
end

function M.markComplete(dir, title)
    local backup = inspectSafe(dir, true)
    if not backup or not backup.managed then return false end
    if backup.completed then return true end
    local marker = dir .. "/" .. MARKER
    title = type(title) == "string" and title:gsub("[%z\r\n]", " "):sub(1, 4096) or ""
    local contents = "Bookshelf edition backup 1\n" .. os.time() .. "\n" .. title .. "\n"
    return not lfs.symlinkattributes(marker, "mode")
        and util.writeToFile(contents, marker, true, false, true)
        and util.readFromFile(marker, "rb") == contents
end

function M.markIncomplete(dir)
    if not isOperation(dir) or not directoryChain(dir) then return false end
    local marker = dir .. "/" .. MARKER
    local mode = lfs.symlinkattributes(marker, "mode")
    return not mode or (mode == "file" and os.remove(marker)) or false
end

local function scan()
    local backups, total = {}, 0
    if directoryChain(root()) then
        local ok = pcall(function()
            for name in lfs.dir(root()) do
                local backup = inspectSafe(root() .. "/" .. name)
                if backup then
                    backups[#backups + 1] = backup
                    total = total + backup.size
                end
            end
        end)
        if not ok then return {}, 0 end
    end
    table.sort(backups, function(a, b)
        if a.date == b.date then return a.dir > b.dir end
        return a.date > b.date
    end)
    return backups, total
end

local function remove(backup)
    local current = inspectSafe(backup.dir)
    if not current or current.dst ~= backup.dst or current.date ~= backup.date
        or current.size ~= backup.size or current.completed ~= backup.completed then return false end
    local guard = backup.dir .. "/" .. (current.completed and MARKER or "paths.txt")
    -- Invalidate recognition before deleting payloads. An interrupted deletion
    -- must go back to the protected state even if some files still remain.
    if lfs.symlinkattributes(guard, "mode") ~= "file" or not os.remove(guard) then return false end
    for _i, entry in ipairs(current.entries) do
        if entry.path ~= guard then
            local parent = entry.path:match("^(.+)/[^/]+$")
            if not directoryChain(parent) or lfs.symlinkattributes(entry.path, "mode") ~= entry.mode then return false end
            local delete = entry.mode == "directory" and lfs.rmdir or os.remove
            if not delete(entry.path) then return false end
        end
    end
    return lfs.rmdir(backup.dir)
end

local function automatic()
    return G_reader_settings:readSetting(AUTO, true) ~= false
end

local function latestOnly()
    return G_reader_settings:readSetting(LATEST, true) ~= false
end

local function numberSetting(key, default, minimum, maximum)
    local value = tonumber(G_reader_settings:readSetting(key, default))
    if not value or value ~= value then return default end
    return math.floor(math.max(minimum, math.min(maximum, value)))
end

function M.prune()
    if not automatic() then return 0 end
    local backups, total = scan()
    local latest, removed, now = {}, 0, os.time()
    local expires = numberSetting(DAYS, 7, 1, 365) * DAY
    local limit = numberSetting(CAP, 1024, 64, 16384) * MIB
    local latest_only = latestOnly()
    for _i, backup in ipairs(backups) do
        if backup.completed and not latest[backup.dst] then latest[backup.dst] = backup end
    end
    for i = #backups, 1, -1 do
        local backup = backups[i]
        if backup.completed then
            local age = now - backup.completed
            local duplicate = latest_only and latest[backup.dst] ~= backup
            if age >= DAY and (duplicate or age >= expires or total > limit) and remove(backup) then
                total = total - backup.size
                removed = removed + 1
            end
        end
    end
    return removed
end

function M.hasSpace(bytes)
    local path = settingsDir()
    if directoryChain(root()) then path = root() end
    local ok, available = pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        local stat = ffi.new("struct statvfs")
        if ffi.C.statvfs(path, stat) == 0 then
            return tonumber(stat.f_bavail) * tonumber(stat.f_frsize)
        end
    end)
    if ok and type(available) == "number" then return available >= bytes end
    if util.diskUsage then
        local read_ok, usage = pcall(util.diskUsage, path)
        if read_ok and usage and type(usage.available) == "number" then return usage.available >= bytes end
    end
end

local function sizeText(bytes)
    if bytes >= GIB then return string.format(_("%.1f GiB"), bytes / GIB) end
    if bytes >= MIB then return string.format(_("%.1f MiB"), bytes / MIB) end
    if bytes >= 1024 then return string.format(_("%.1f KiB"), bytes / 1024) end
    return string.format(_("%d bytes"), bytes)
end

local function confirm(message, callback)
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new{
        text = message,
        ok_text = _("Delete"),
        ok_callback = callback,
    })
end

function M.show()
    local MenuHost = require("lib/bookshelf_menu_host")
    local backups, total = scan()
    local rows, host = {}
    local function delete(backups_to_remove)
        local clean = true
        for _i, backup in ipairs(backups_to_remove) do
            if not remove(backup) then clean = false end
        end
        MenuHost.close(host)
        M.show()
        if not clean then
            require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
                text = _("Some edition backups could not be deleted."),
            })
        end
    end
    for _i, backup in ipairs(backups) do
        rows[#rows + 1] = {
            text = string.format(_("%s · %s · %s"),
                os.date("%Y-%m-%d %H:%M", backup.date), sizeText(backup.size), backup.title),
            callback = function()
                confirm(string.format(_("Delete the edition backup for %s?"), backup.title),
                    function() delete({backup}) end)
            end,
        }
    end
    if #rows > 0 then
        rows[#rows + 1] = {
            text = _("Clear all edition backups"),
            callback = function()
                confirm(_("Delete all listed edition backups?"), function() delete(backups) end)
            end,
        }
    else
        rows[1] = {text = _("No edition backups"), enabled_func = function() return false end}
    end
    host = MenuHost.show{
        title = string.format(_("Edition backups (%s)"), sizeText(total)),
        item_table = rows,
    }
    return host
end

local function numberRow(key, default, minimum, maximum, step, title, format)
    return {
        text_func = function()
            return string.format(format, numberSetting(key, default, minimum, maximum))
        end,
        callback = function(menu)
            require("ui/uimanager"):show(require("ui/widget/spinwidget"):new{
                title_text = title,
                value = numberSetting(key, default, minimum, maximum),
                value_min = minimum,
                value_max = maximum,
                value_step = step,
                ok_text = _("Set"),
                callback = function(spin)
                    G_reader_settings:saveSetting(key, spin.value)
                    if menu then menu:updateItems() end
                end,
            })
        end,
    }
end

function M.settings()
    return require("lib/bookshelf_menu_host").show{
        title = _("Edition backup settings"),
        item_table = {
            {
                text = _("Automatic cleanup"),
                checked_func = automatic,
                callback = function() G_reader_settings:saveSetting(AUTO, not automatic()) end,
            },
            {
                text = _("Keep only the latest backup per book"),
                checked_func = latestOnly,
                callback = function() G_reader_settings:saveSetting(LATEST, not latestOnly()) end,
            },
            numberRow(DAYS, 7, 1, 365, 1, _("Backup retention"),
                _("Backup retention (%d days)")),
            numberRow(CAP, 1024, 64, 16384, 64, _("Backup storage limit"),
                _("Soft storage limit (%d MiB)")),
            {text = _("Protect new backups for 24 hours"), enabled_func = function() return false end},
        },
    }
end

return M
