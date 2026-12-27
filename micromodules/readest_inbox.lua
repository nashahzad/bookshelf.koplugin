-- Readest downloads are flat. Only inspect the configured Inbox, never
-- mistake every EPUB in the KOReader home directory for a new arrival.
local _ = require("lib/bookshelf_i18n").gettext
local title = _("Readest Inbox")

local function folder()
    local opts = G_reader_settings:readSetting("readest_sync")
    local path = type(opts) == "table" and opts.library_download_dir
    if type(path) ~= "string" then return end
    path = path:gsub("/+$", "")
    if path:lower():match("/inbox$") then return path end
end

local function stem(name)
    -- Readest appends " (1)" on a collision. A Calibre ID can look
    -- identical, so the comparison is a hint, never an overwrite rule.
    return name:lower():gsub("%.epub$", ""):gsub(" %(%d+%)$", "")
end

local function scan(path)
    local lfs = require("libs/libkoreader-lfs")
    local last = G_reader_settings:readSetting("lastfile")
    local name = type(last) == "string" and last:match("([^/]+)$")
    local target = name and name:lower():match("%.epub$") and
        last:sub(1, #path + 1) ~= path .. "/" and
        lfs.attributes(last, "mode") == "file" and stem(name)
    local count, match, first, files = 0, nil, nil, {}
    for file in lfs.dir(path) do
        if file:sub(1, 1) ~= "." and file:lower():match("%.epub$") then
            local full = path .. "/" .. file
            if lfs.attributes(full, "mode") == "file" then
                count = count + 1
                files[count] = full
                first = first or full
                if stem(file) == target then match = full end
            end
        end
    end
    return count, match, first, files
end

local function inspect()
    local path = folder()
    if not path then return nil, _("Set the Readest download folder to Inbox") end
    local ok, count, match, first, files = pcall(scan, path)
    if not ok then return nil, _("Inbox folder unavailable") end
    local hint = match and _("Possible update to your last book")
        or (count > 0 and _("Review downloads") or _("No EPUBs waiting"))
    return path, hint, count, match or first, files
end

local function notice(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
end

-- Only examine the immediate book folders on an explicit tap. Files with
-- the same stem are candidates, never proof of edition identity.
local function library(inbox, incoming)
    local lfs = require("libs/libkoreader-lfs")
    local root = inbox:match("^(.+)/[^/]+$")
    if not root or root ~= G_reader_settings:readSetting("home_dir") then return end
    local key = stem(incoming:match("[^/]+$"))
    local matches, folders, books = {}, {}, {}
    -- Calibre exports "Title - Author (ID)". Require the entire Inbox
    -- title and a trailing numeric ID before suggesting this variant.
    local prefix = key .. " - "
    for dir in lfs.dir(root) do
        local folder = root .. "/" .. dir
        if dir:sub(1, 1) ~= "." and not dir:match("%.sdr$") and folder ~= inbox
                and lfs.attributes(folder, "mode") == "directory" then
            folders[#folders + 1] = dir
            local list = {}
            books[dir] = list
            for name in lfs.dir(folder) do
                local lower = name:lower()
                local calibre = lower:sub(1, #prefix) == prefix
                    and lower:sub(#prefix + 1):match("^%S.* %(%d+%)%.epub$")
                if name:sub(1, 1) ~= "." and lower:match("%.epub$")
                        and lfs.attributes(folder .. "/" .. name, "mode") == "file" then
                    list[#list + 1] = name
                    if stem(name) == key or calibre then
                        matches[#matches + 1] = dir .. "/" .. name
                    end
                end
            end
            table.sort(list)
        end
    end
    table.sort(matches)
    table.sort(folders)
    return { root = root, matches = matches, folders = folders, books = books }
end

local function pick(heading, choices)
    local ui = require("ui/uimanager")
    local menu
    for _, item in ipairs(choices) do
        local action = item.callback
        item.callback = function()
            ui:close(menu)
            if action then action() end
        end
    end
    menu = require("ui/widget/menu"):new{
        title = heading, item_table = choices, multilines_forced = true, multilines_show_more_text = true,
    }
    ui:show(menu)
end

local function progress(file)
    local ok, pct, has_data = pcall(function()
        local doc = require("docsettings")
        local side = doc:findSidecarFile(file)
        if not side then return nil, false end
        return doc.openSettingsFile(side).data.percent_finished, true
    end)
    if not ok then return _("Progress unavailable"), false end
    if type(pct) ~= "number" then return _("Unread"), has_data end
    return string.format("%.0f%%", pct * 100), has_data
end

local function apply(ctx, incoming, existing, filing, use_incoming)
    local ui = require("ui/uimanager")
    local ButtonDialog = require("ui/widget/buttondialog")
    local ok, backup, undo, refreshed = pcall(function()
        local update = require("lib/bookshelf_inbox_update")
        if filing then return update.fileNew(incoming, existing) end
        return update.replace(incoming, existing, use_incoming)
    end)
    if not ok and backup == "bookshelf_no_space" then
        local warning
        warning = ButtonDialog:new{
            title = _("Not enough free space. No books were moved."),
            buttons = { {
                { text = _("Cancel"), callback = function() ui:close(warning) end },
                { text = _("Manage backups"), callback = function()
                    ui:close(warning)
                    require("lib/bookshelf_edition_backups").show()
                end },
            } },
        }
        return ui:show(warning)
    end
    if not ok then return notice(_("Update stopped.") .. "\n" .. tostring(backup)) end
    local function redraw()
        local bw = ctx.bw
        if ui.isWidgetShown and (not bw or not ui:isWidgetShown(bw)) then
            bw = ui:getTopmostVisibleWidget()
        end
        if not bw or not bw.softRefresh then return false end
        -- The parked reader may just have built a fresh tree, before
        -- the file move. Invalidate it even on a fully visible Home.
        bw._hero_book_cache, bw._preview_book = nil, nil
        bw._metadata_dirty_force_full_refresh = true
        local rebuilt = pcall(bw.softRefresh, bw)
        if rebuilt and ui.setDirty then ui:setDirty(bw, "full") end
        return rebuilt
    end
    refreshed = redraw() and refreshed
    local done
    done = ButtonDialog:new{
        title = (filing and _("Book moved.") or _("Book updated. Check your place before syncing."))
            .. (refreshed and "" or "\n" .. _("Restart KOReader to refresh the cover.")),
        buttons = {
            { { text = _("Done"), callback = function() ui:close(done) end },
              { text = _("Undo"), callback = function()
                ui:close(done)
                local restored, reason = pcall(undo)
                redraw()
                notice(restored and _("Download restored to Inbox.")
                    or (tostring(reason) .. "\n" .. backup))
                end },
              { text = _("Backups"), callback = function()
                    ui:close(done)
                    require("lib/bookshelf_edition_backups").show()
                end } },
        },
    }
    ui:show(done)
end

local function review(ctx, path, incoming, existing, options)
    local ui = require("ui/uimanager")
    local lfs = require("libs/libkoreader-lfs")
    local ButtonDialog = require("ui/widget/buttondialog")
    local dir, name = existing:match("^(.+)/([^/]+)$")
    local function details(folder, file, read)
        return table.concat({folder:match("[^/]+$"),
            string.format("%.2f MiB", (lfs.attributes(file, "size") or 0) / 1048576), read}, "  ·  ")
    end
    local incoming_name = incoming:match("([^/]+)$")
    local key = stem(incoming_name)
    local author = name:sub(1, #key):lower() == key
        and name:sub(#key + 1):match("^ %- (.+ %(%d+%))%.[Ee][Pp][Uu][Bb]$")
    local different = not author and stem(name) ~= key
    local original = progress(existing)
    local download, has_data = progress(incoming)
    local dialog
    local function replace(use_incoming)
        ui:close(dialog)
        apply(ctx, incoming, existing, false, use_incoming)
    end
    dialog = ButtonDialog:new{
        title = (author and incoming_name or name):gsub("%.[Ee][Pp][Uu][Bb]$", ""),
        title_align = "center", use_info_style = false,
        buttons = {
            { { text = _("Replace · Keep original progress"), callback = function() replace(false) end } },
            { { text = _("Replace · Use Inbox progress"), enabled = has_data,
                callback = function() replace(true) end } },
            { { text = _("Cancel"), callback = function() ui:close(dialog) end },
              { text = _("Other options"), callback = function() ui:close(dialog); options() end } },
        },
    }
    local suffix = incoming_name:match(" (%(%d+%))%.[Ee][Pp][Uu][Bb]$")
    local label = path .. (suffix and (" " .. suffix) or "")
    dialog:addWidget(require("ui/widget/textboxwidget"):new{
        not_focusable = true, alignment = "center",
        width = dialog:getAddedWidgetAvailableWidth(),
        face = require("ui/font"):getFace("infofont", 17),
        text = table.concat({
            (different and (_("Download") .. " ? " .. incoming_name) or author or ""), details(dir, existing, original), details(label, incoming, download), "",
            _("Back up and replace this book?"),
            _("Highlights may shift."),
        }, "\n"),
    })
    ui:show(dialog)
end

return {
    key = "readest_inbox", title = title, category = "shelf", min_w = 2,
    inspect = inspect,
    summary = _("Compare downloads with your library."),
    tap_feedback = true,
    show_on_shelf = function()
        local _, _, count = inspect()
        return count ~= 0
    end,
    render = function(ctx)
        local hint, count = _("Review downloads"), 2
        if not ctx.preview then
            local path
            path, hint, count = inspect()
        end
        return require("lib/bookshelf_module_kit").valueCard{
            width = ctx.width, height = ctx.height, scale_pct = ctx.scale,
            heading = title, value = count and tostring(count) or "-", sub = hint,
        }
    end,
    on_tap = function(ctx)
        local path, hint, count, focus, files = inspect()
        if not path or count == 0 then return notice(hint) end
        local function selectFile(file)
            local ok, lib = pcall(library, path, file)
            if not ok or not lib then return notice(_("Library scan failed")) end
            local name = file:match("[^/]+$")
            local options
            local function compare(relative)
                require("lib/bookshelf_reader_park").runInFileManager(function()
                    require("ui/uimanager"):nextTick(function()
                        review(ctx, path, file, lib.root .. "/" .. relative, options)
                    end)
                end)
            end
            local function move(dir)
                local ui = require("ui/uimanager")
                local dialog
                dialog = require("ui/widget/buttondialog"):new{
                    title = name, use_info_style = false,
                    buttons = {
                        { { text = _("Move to") .. " " .. dir, callback = function()
                            ui:close(dialog)
                            require("lib/bookshelf_reader_park").runInFileManager(function()
                                ui:nextTick(function()
                                    apply(ctx, file, lib.root .. "/" .. dir .. "/" .. name, true)
                                end)
                            end)
                        end } },
                        { { text = _("Cancel"), callback = function() ui:close(dialog) end } },
                    },
                }
                ui:show(dialog)
            end
            local function chooseBook(dir)
                local choices = {}
                for _, book in ipairs(lib.books[dir]) do
                    local relative = dir .. "/" .. book
                    choices[#choices + 1] = { text = book, callback = function() compare(relative) end }
                end
                pick(dir, choices)
            end
            local function chooseFolder(filing)
                local choices = {}
                for _, folder in ipairs(lib.folders) do
                    local dir = folder
                    if filing or #lib.books[dir] > 0 then
                        choices[#choices + 1] = { text = dir, callback = function()
                            if filing then move(dir) else chooseBook(dir) end
                        end }
                    end
                end
                if filing then
                    choices[#choices + 1] = { text = _("+ New folder"), callback = function()
                        require("lib/bookshelf_folder_manager").create(ctx.bw, function(folder)
                            if folder and folder:match("^(.+)/[^/]+$") == lib.root then
                                move(folder:match("[^/]+$"))
                            end
                        end)
                    end }
                end
                if #choices == 0 then return notice(_("No eligible folders")) end
                pick(filing and _("Move to folder") or _("Choose a book to replace"), choices)
            end
            options = function()
                local choices = {}
                for _, match in ipairs(lib.matches) do
                    local relative = match
                    choices[#choices + 1] = {
                        text = relative:gsub("/", " ? ", 1),
                        mandatory = progress(lib.root .. "/" .. relative),
                        callback = function() compare(relative) end,
                    }
                end
                if lib.books["Web Novels"] then
                    choices[#choices + 1] = { text = _("Move to Web Novels"), callback = function() move("Web Novels") end }
                end
                choices[#choices + 1] = { text = _("Move to another folder"), callback = function() chooseFolder(true) end }
                choices[#choices + 1] = { text = _("Choose a book to replace"), callback = function() chooseFolder(false) end }
                choices[#choices + 1] = { text = _("Cancel") }
                pick(#lib.matches > 1 and _("Choose a match") or name, choices)
            end
            if #lib.matches == 1 then return compare(lib.matches[1]) end
            options()
        end
        if count == 1 then return selectFile(focus) end
        table.sort(files)
        local items = {}
        for _, file in ipairs(files) do
            local chosen = file
            items[#items + 1] = { text = chosen:match("[^/]+$"), callback = function() selectFile(chosen) end }
        end
        pick(title, items)
    end,
}
