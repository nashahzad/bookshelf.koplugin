-- Narrow integration points for the Reading Room fork. Keep UI dependencies lazy.
local Hooks = {}

function Hooks.menuItems(items, FOLDER_ICON, _)
    local rows = {
        { id = "rr_manage", type = "action", label = _("Manage folders"),
            icon = FOLDER_ICON, room = "folders" },
        { id = "rr_inbox", type = "folder", label = _("Readest Inbox"), room = "inbox",
            children = {
                { id = "rr_review", type = "action", label = _("Review downloads"), room = "review" },
                { id = "rr_backups", type = "action", label = _("Manage backups"), room = "backups" },
                { id = "rr_retention", type = "action", label = _("Backup settings"), room = "settings" },
            } },
    }
    for i = #items, 1, -1 do table.insert(rows, 1, items[i]) end
    return rows
end

function Hooks.activate(action, bw, Modules)
    if action == "folders" then
        require("lib/bookshelf_folder_manager").show(bw)
    elseif action == "review" then
        local inbox = Modules.get("readest_inbox")
        if inbox then inbox.on_tap{bw = bw} end
    elseif action == "backups" then
        require("lib/bookshelf_edition_backups").show()
    elseif action == "settings" then
        require("lib/bookshelf_edition_backups").settings()
    end
end

-- Folder drills otherwise inherit Home's activity order when the tab
-- specifies only a top-level sort. Honour explicit within-folder choices.
function Hooks.folderOrder(chip, sp)
    if sp and #sp >= 2 then
        local within = {}
        for i = 2, #sp do within[#within + 1] = sp[i] end
        return within
    end
    if chip == "rr_folders" or chip == "all" then
        return { { key = "title", folder_titles = true } }
    end
end

function Hooks.visibleModules(mods)
    local registry = require("lib/bookshelf_start_menu_modules")
    local visible = {}
    for _, entry in ipairs(mods) do
        local ok, show = pcall(function()
            local spec = registry.get(entry.module)
            if spec and spec.show_on_shelf then return spec.show_on_shelf(entry) end
        end)
        if not ok or show ~= false then visible[#visible + 1] = entry end
    end
    if #visible == 0 then return nil end
    return visible
end

function Hooks.buildHome(bw, tabs, logger, hero, chips, width, pad, footer_h, header_h)
    if bw.chip ~= "all" or #bw._drilldown_path > 0 or bw._expanded
            or bw._shelf_module_edit or bw._selection:isActive() then return end
    local tab = tabs.getById(bw.chip)
    if not (tab and tab.theme == "Reading Room" and tab.source and tab.source.kind == "library") then return end
    local ok, built = pcall(function()
        return require("lib/bookshelf_reading_room").build(bw, tab, {
            hero = hero, chips = chips, width = width, pad = pad,
            footer_h = footer_h, header_h = header_h,
        })
    end)
    if not ok then logger.warn("Reading Room layout failed", built) end
    return ok and built
end

-- The stock updater installs upstream archives over the running plugin.
function Hooks.protectUpdates(updater, notify)
    updater.checkBackground = function() end
    updater.check = notify
    updater.install = notify
    updater.installBranch = notify
    updater.installLatestStable = notify
end

return Hooks
