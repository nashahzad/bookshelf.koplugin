-- The Reading Room's Home page uses the existing hero, tabs and book cells.
local Repo = require("lib/bookshelf_book_repository")
local _ = require("lib/bookshelf_i18n").gettext
local BB = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Input = require("ui/widget/container/inputcontainer")
local Frame = require("ui/widget/container/framecontainer")
local Center = require("ui/widget/container/centercontainer")
local Left = require("ui/widget/container/leftcontainer")
local Text = require("lib/bookshelf_colour_text")
local Horizontal = require("ui/widget/horizontalgroup")
local Vertical = require("ui/widget/verticalgroup")
local Gap = require("ui/widget/verticalspan")
local Space = require("ui/widget/horizontalspan")
local floor = math.floor
local green = BB.ColorRGB32(39, 86, 75, 255)
local ink = BB.ColorRGB32(37, 39, 31, 255)
local paper = BB.ColorRGB32(249, 245, 232, 255)
local Room = {}

local function label(text, w, h, size, color, heading)
    local box = heading and Left or Center
    return box:new{
        dimen = Geom:new{ w = w, h = h },
        Text:new{
            text = text, max_width = w, fgcolor = color, bold = not heading,
            face = Font:getFace(heading and "cfont" or "smallinfofont", size),
        },
    }
end

local function tap(child, callback)
    local size = child:getSize()
    local button = Input:new{ dimen = Geom:new{ w = size.w, h = size.h }, child }
    button.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = button.dimen } } }
    function button:onTap()
        callback()
        return true
    end
    return button
end

local function parent(book)
    return book.filepath:match("^(.+)/[^/]+$")
end

local slots = 4

local function recentBooks(inbox_prefix)
    local lfs = require("libs/libkoreader-lfs")
    local items, seen = {}, {}
    for _, entry in ipairs(require("readhistory").hist or {}) do
        local path = entry.file
        if path and not entry.dim and not seen[path] and path:sub(1, #inbox_prefix) ~= inbox_prefix then
            seen[path] = true
            if lfs.attributes(path, "mode") == "file" then
                local book = Repo.buildBookMeta(path)
                if book then
                    items[#items + 1] = book
                    if #items == slots then break end
                end
            end
        end
    end
    return items
end

local function recentFolders(books, home, inbox_prefix)
    local folders, seen = {}, {}
    for _, book in ipairs(books) do
        local path = parent(book)
        if path and path ~= home and not seen[path] and book.filepath:sub(1, #inbox_prefix) ~= inbox_prefix then
            folders[#folders + 1], seen[path] = path, true
            if #folders == 3 then break end
        end
    end
    return folders
end

local function shortcuts(bw, folders, w, h, gap)
    local row = Horizontal:new{}
    local cell = floor((w - gap * (#folders - 1)) / #folders)
    local border = math.max(1, floor(gap / 8))
    for i, path in ipairs(folders) do
        if i > 1 then row[#row + 1] = Space:new{ width = gap } end
        local name = path:match("([^/]+)$")
        row[#row + 1] = tap(Frame:new{
            padding = 0, bordersize = border, color = ink,
            label(name .. "  ›", cell - 2 * border, h - 2 * border, 16, ink),
        }, function() bw:_expandFolder{ path = path } end)
    end
    return row
end

local function inbox(bw, w, h)
    local mod = require("lib/bookshelf_start_menu_modules").get("readest_inbox")
    if not mod or not mod.inspect then return end
    local _, hint, count = mod.inspect()
    if not count or count < 1 then return end
    local action = floor(w * 0.24)
    local text_w = w - action
    local half = floor(h / 2)
    return tap(Frame:new{
        padding = 0, bordersize = 0, background = green,
        Horizontal:new{
            Vertical:new{
                label(mod.title .. "   /   " .. count, text_w, half, 14, paper),
                label(hint, text_w, h - half, 17, paper),
            },
            Center:new{
                dimen = Geom:new{ w = action, h = h },
                Frame:new{
                    padding = 0, bordersize = 0, background = paper,
                    label(require("lib/bookshelf_i18n").gettext("Review"), floor(action * .8), half, 16, green),
                },
            },
        },
    }, function() mod.on_tap{ bw = bw } end)
end

function Room.build(bw, tab, layout)
    local w, pad = layout.width, layout.pad
    local free = bw.height - layout.header_h - layout.footer_h - 3 * pad
    if free < w * .35 then return false end
    local home = require("lib/bookshelf_home_dir").get()
    local prefix = (home or ""):gsub("/+$", "")
    local inbox_prefix = prefix .. "/Inbox/"
    local saved = require("lib/bookshelf_settings_store").read("reading_room_shortcuts")
    local folders = require("lib/bookshelf_folder_manager").resolveShortcuts(saved, home and (prefix ~= "" and prefix or "/"))
    local manual = folders ~= nil
    if not manual then
        local books = Repo.getBySource(tab.source, tab.filter, tab.sort_priority, 0, 400, { light_only = true })
        folders = recentFolders(books or {}, home, inbox_prefix)
    end
    local items = recentBooks(inbox_prefix)
    local body = Vertical:new{ align = "left", layout.hero }
    local function add(widget) body[#body + 1] = widget end
    if layout.chips then
        add(Gap:new{ width = pad })
        add(layout.chips)
    end
    add(Gap:new{ width = pad })
    local line = floor(math.min(w * .077, free * .125))
    local alert = inbox(bw, w, 2 * line)
    if alert then
        add(alert)
        add(Gap:new{ width = pad })
        free = free - 2 * line - pad
    end
    if #folders > 0 and (not alert or manual) then
        add(label(manual and _("Pinned folders") or _("Recent folders"), w, line, 20, ink, true))
        add(shortcuts(bw, folders, w, line, floor(pad * .65)))
        add(Gap:new{ width = pad })
        free = free - 2 * line - pad
    end
    local action = floor(w * .30)
    local heading = Horizontal:new{
        label(_("Recently opened"), w - action, line, 22, ink, true),
        label(_("See all") .. "  ›", action, line, 15, green),
    }
    add(tap(heading, function() bw:_selectChip("recent") end))
    local height = free - line
    local row
    if #items > 0 then
        local opts = bw:_shelfCallbacks()
        opts.width, opts.height, opts.n_slots, opts.gap = w, height, slots, pad
        opts.items, opts.in_series, opts.show_titles = items, false, true
        opts.label_mode = "title"
        opts.on_book_tap = function(book) bw:_openBook(book) end
        row = require("lib/bookshelf_shelf_row").new(opts)
        add(row)
    else
        add(label(_("No recent reads yet · Open a book and it will appear here"), w, line, 16, ink))
    end

    -- A refresh needs to rebuild both the alert and the recent books,
    -- so leave the regular pageable shelf's in-place swap targets unset.
    bw._shelf_dims, bw._inner_vgroup, bw._spine_badges = nil, nil, nil
    bw._hero_parent, bw._page_items = body, items
    bw._cursor, bw.page, bw._total_pages, bw._total_items = 1, 1, 1, #items
    bw._spine_books_total, bw._spine_books_before, bw._spine_books_shown = nil, nil, nil
    bw._spine_shown, bw._spine_next_item, bw._spine_skip = #items, nil, 0
    if row then
        bw:_kickOffMissingMetaExtraction(items, row.cover_w, row.cover_h,
            bw._hero_dims.hero_cover_w, bw._hero_dims.hero_cover_h)
    end
    bw:_attachTopPanel(body, { band_h = layout.header_h, content_w = w, PAD = pad })
    local screen = Geom:new{ w = bw.width, h = bw.height }
    bw[1] = require("ui/widget/overlapgroup"):new{
        dimen = screen, allow_mirroring = false,
        Frame:new{ width = bw.width, height = bw.height, padding = pad,
            bordersize = 0, background = paper, body },
        require("ui/widget/container/bottomcontainer"):new{
            dimen = screen:copy(), bw:_buildFooterRow(w, 1, layout.footer_h),
        },
    }
    bw._overlap_group = bw[1]
    return true
end

return Room
