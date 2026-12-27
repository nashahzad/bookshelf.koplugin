local t = dofile("tests/_helpers.lua").runner()
local opts, files, opened, closed, msg = {}, {}, nil, false, nil
local path = "/books/Inbox"
G_reader_settings = { readSetting = function(_, key)
    if key == "readest_sync" then return opts end
    if key == "lastfile" then return "/books/Web Novels/Sample.epub" end
end }
package.loaded["lib/bookshelf_i18n"] = { gettext = function(s) return s end }
package.loaded["lib/bookshelf_module_kit"] = { valueCard = function(s) return s end }
package.loaded["libs/libkoreader-lfs"] = {
    dir = function(p)
        assert(p == path and files)
        local n = 0
        return function() n = n + 1; return files[n] end
    end,
    attributes = function(p)
        if p == path or p:match("folder.epub$") then return "directory" end
        return "file"
    end,
}
package.loaded["ui/widget/infomessage"] = { new = function(_, m) return m end }
package.loaded["ui/uimanager"] = {
    show = function(_, m) msg = m.text end,
    nextTick = function(_, cb) cb() end,
}
package.loaded["apps/filemanager/filemanager"] = { instance = { file_chooser = {
    changeToPath = function(_, p, file) assert(p == path); opened = file end,
} } }
local mod = dofile("micromodules/readest_inbox.lua")
local ctx = { bw = { onClose = function() closed = true end } }

t.test("home folder is never treated as an inbox", function()
    opts.library_download_dir = "/books"
    assert(mod.render(ctx).value == "-")
    mod.on_tap(ctx)
    assert(msg and not closed)
end)
t.test("empty folder leaves shelf in place", function()
    opts.library_download_dir = path .. "/"
    assert(mod.render(ctx).value == "0")
    mod.on_tap(ctx)
    assert(not closed)
end)
t.test("only completed visible EPUB files count", function()
    files = { "other.epub", ".hidden.epub", "folder.epub", "doc.epub.part", "Sample (1).EPUB" }
    local card = mod.render(ctx)
    assert(card.value == "2" and card.sub:match("Possible update"))
end)
t.test("multiple downloads stay in Bookshelf on scan failure", function()
    local menu
    local ui = package.loaded["ui/uimanager"]
    package.loaded["ui/widget/buttondialog"] = { new = function(_,m) return m end }
    package.loaded["ui/widget/menu"] = { new = function(_,m) return m end }
    ui.close = function() end
    ui.show = function(_,m) menu = m end
    mod.on_tap(ctx)
    assert(#menu.item_table==2 and not closed)
    menu.item_table[1].callback()
    assert(not closed and not opened and menu.text:find("Library scan failed"))
end)
t.test("storage failure and picker preview", function()
    files = nil
    assert(mod.render(ctx).value == "-")
    assert(mod.render{preview=true}.value == "2")
end)
t.test("empty shelf card returns after downloading and stays in the menu", function()
    files = {}
    assert(not mod.show_on_shelf() and mod.render(ctx).value == "0")
    files = { "incoming.epub.part" }
    assert(not mod.show_on_shelf())
    files = { "incoming.epub" }
    assert(mod.show_on_shelf())
end)
-- A matching download opens a comparison, never either book directly.
t.test("review progress after reader closes, replace, cancel and undo", function()
    local previous = G_reader_settings.readSetting
    G_reader_settings.readSetting = function(self,key)
        if key == "home_dir" then return "/books" end
        return previous(self,key)
    end
    local lfs = package.loaded["libs/libkoreader-lfs"]
    local ui = package.loaded["ui/uimanager"]
    local dialog
    local original = "/books/Web Novels/Sample.epub"
    local listings = { ["/books"] = {"Inbox", "Web Novels"}, [path] = {"Sample (1).epub"},
        ["/books/Web Novels"] = {"Sample.epub"} }
    lfs.dir = function(dir)
        local i = 0
        return function() i = i + 1; return listings[dir][i] end
    end
    lfs.attributes = function(p, k)
        if k == "size" then return 1048576 end
        return listings[p] and "directory" or "file"
    end
    package.loaded["ui/widget/textboxwidget"] = { new = function(_,m) return m end }
    package.loaded["ui/font"] = { getFace = function() end }
    package.loaded["ui/widget/buttondialog"] = { new = function(_,m)
        function m:getAddedWidgetAvailableWidth() return 900 end
        function m:addWidget(body) self.body = body.text end
        return m
    end }
    ui.show = function(_,m) dialog = m end
    ui.close = function() end
    package.loaded["apps/filemanager/filemanager"].instance.file_chooser.changeToPath =
        function(_,dir,file) opened = file end
    opened = nil
    local incoming = path .. "/Sample (1).epub"
    local pending, parked, choice, undone = nil, true, nil, false
    local refreshes = 0
    ctx.bw._tree_fresh = true
    function ctx.bw:softRefresh()
        if self._tree_fresh and not self._metadata_dirty_force_full_refresh then return end
        self._metadata_dirty_force_full_refresh = nil
        refreshes = refreshes + 1
    end
    local scores = { [original] = 0.63, [incoming] = 0.82 }
    package.loaded["lib/bookshelf_reader_park"] = { runInFileManager = function(cb)
        parked = false
        cb()
    end }
    local tick = ui.nextTick
    ui.nextTick = function(_, cb) assert(not parked); pending = cb end
    package.loaded["docsettings"] = {
        findSidecarFile = function(_, file) return scores[file] and file end,
        openSettingsFile = function(file) return { data = { percent_finished = scores[file] } } end,
    }
    package.loaded["lib/bookshelf_inbox_update"] = { replace = function(src, dst, use_incoming)
        assert(src == incoming and dst == original)
        choice = use_incoming
        return "backup", function() undone = true end, true
    end }
    mod.on_tap(ctx)
    assert(not parked and not dialog and pending)
    pending()
    ui.nextTick = tick
    assert(not opened and dialog.body:find("1.00 MiB",1,true))
    assert(dialog.body:find("63%",1,true) and dialog.body:find("82%",1,true))
    assert(dialog.body:find("Web Novels",1,true) and dialog.body:find("Inbox",1,true))
    assert(select(2, dialog.title:gsub("Sample","")) == 1)
    dialog.buttons[3][1].callback()
    assert(choice == nil and not opened)
    mod.on_tap(ctx)
    assert(dialog.buttons[2][1].enabled)
    dialog.buttons[2][1].callback()
    assert(choice == true and refreshes == 1)
    dialog.buttons[1][2].callback()
    assert(refreshes == 2 and undone and dialog.text:find("restored"))
    scores[incoming] = nil
    mod.on_tap(ctx)
    assert(dialog.buttons[2][1].enabled == false and dialog.body:find("Unread"))
    dialog.buttons[1][1].callback()
    assert(choice == false)
    dialog.buttons[1][1].callback()
    listings["/books/Web Novels"][2] = "Sample (2).epub"
    dialog = nil
    mod.on_tap(ctx)
    assert(dialog.title == "Choose a match" and not opened)
    assert(dialog.item_table[1].text:find("Sample (2)",1,true))
    assert(dialog.item_table[2].text:find("Sample.epub",1,true))
    dialog.item_table[1].callback()
    assert(dialog.title=="Sample (2)")
    dialog.buttons[3][2].callback()
    dialog.item_table[2].callback()
    assert(dialog.title=="Sample")
    local title = "A Fictional Example with a Long Title"
    listings[path] = {title .. ".epub"}
    listings["/books/Web Novels"] = {title .. " - exampleauthor (alias) (901).epub"}
    closed = false
    mod.on_tap(ctx)
    assert(not closed and dialog.title == title and dialog.body:find("exampleauthor"))
    listings["/books/Web Novels"] = {title .. " Part 2 - Author (902).epub"}
    mod.on_tap(ctx)
    assert(not closed and dialog.item_table[1].text=="Move to Web Novels")
    local moved
    local backups_opened
    package.loaded["lib/bookshelf_edition_backups"]={show=function() backups_opened=true end}
    package.loaded["lib/bookshelf_folder_manager"]={create=function(bw,cb)
        assert(bw==ctx.bw)
        cb("/books/New series")
    end}
    package.loaded["lib/bookshelf_inbox_update"].fileNew=function(src,dst)
        moved=dst
        return "backup",function() moved=nil end,true
    end
    dialog.item_table[1].callback()
    assert(not moved)
    dialog.buttons[1][1].callback()
    assert(moved=="/books/Web Novels/"..title..".epub")
    dialog.buttons[1][2].callback()
    assert(not moved)
    mod.on_tap(ctx)
    dialog.item_table[3].callback()
    dialog.item_table[1].callback()
    dialog.item_table[1].callback()
    assert(dialog.title:find("Part 2") and dialog.body:find("Download") and not closed)
    mod.on_tap(ctx)
    dialog.item_table[2].callback()
    dialog.item_table[1].callback()
    dialog.buttons[2][1].callback()
    assert(not moved and not closed)
    mod.on_tap(ctx)
    dialog.item_table[2].callback()
    dialog.item_table[2].callback()
    assert(dialog.buttons[1][1].text=="Move to New series" and not moved)
    dialog.buttons[1][1].callback()
    assert(moved=="/books/New series/"..title..".epub")
    dialog.buttons[1][3].callback()
    assert(backups_opened)
    backups_opened=false
    package.loaded["lib/bookshelf_inbox_update"].fileNew=function() error("bookshelf_no_space",0) end
    mod.on_tap(ctx)
    dialog.item_table[1].callback()
    dialog.buttons[1][1].callback()
    dialog.buttons[1][2].callback()
    assert(backups_opened)
end)
t.done()
