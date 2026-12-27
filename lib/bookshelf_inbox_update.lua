-- A confirmed Inbox filing or edition swap. The journal and originals stay
-- outside Books, even when a later cache refresh fails.
local M = {}
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("lib/bookshelf_i18n").gettext

local function check(ok, reason)
    if not ok then error(reason, 0) end
    return ok
end

local function exists(path) return lfs.attributes(path, "mode") ~= nil end
local function move(a, b)
    return not exists(b) and os.rename(a, b)
end

local function write(path, bytes)
    check(not exists(path) and util.writeToFile(bytes, path, true, false, true)
        and util.readFromFile(path, "rb") == bytes, _("Could not verify recovery data."))
end

local function validateZip(path)
    local f = check(io.open(path, "rb"), _("Cannot read the download."))
    local len = f:seek("end")
    local head = f:seek("set", 0) and f:read(256)
    local tail = len and f:seek("set", math.max(0, len - 65557)) and f:read("*a")
    f:close()
    check(head and head:sub(1,4) == "PK\003\004" and tail
        and tail:find("PK\005\006", 1, true)
        and (tail:find("META-INF/container.xml", 1, true) or head:find("application/epub+zip",1,true)), _("Download is incomplete or not a recognised EPUB."))
end

local function context(src, dst, filing)
    local home = G_reader_settings:readSetting("home_dir")
    local opts = G_reader_settings:readSetting("readest_sync") or {}
    local inbox = home .. "/Inbox"
    local sub = dst:sub(#home + 2):match("^([^/]+)/[^/]+$")
    check(opts.library_download_dir and opts.library_download_dir:gsub("/+$","") == inbox
        and src:match("^(.+)/[^/]+$") == inbox and dst:sub(1,#home+1) == home .. "/"
        and sub and sub:sub(1,1) ~= "." and sub:lower() ~= "inbox"
        and src:lower():match("%.epub$") and dst:lower():match("%.epub$")
        and lfs.attributes(src,"mode") == "file"
        and (filing or lfs.attributes(dst,"mode") == "file"),
        _("Files changed. Open the Inbox again."))
    if filing then
        local folder = home .. "/" .. sub
        local mode = lfs.symlinkattributes or lfs.attributes
        check(not sub:lower():match("%.sdr$")
            and dst == folder .. "/" .. src:match("[^/]+$") and not dst:find("\\",1,true)
            and mode(folder,"mode") == "directory" and mode(src,"mode") == "file"
            and not mode(dst,"mode") and not mode(dst:sub(1,-6)..".sdr","mode"),
            _("Choose an existing folder without a matching book or reading data."))
    end
    local busy = require("lib/bookshelf_file_ops").inUsePaths()
    check(not busy[src] and not busy[dst], _("Close the book in KOReader before updating it."))
    local doc = require("docsettings")
    check(G_reader_settings:readSetting("document_metadata_folder", "doc") == "doc",
        _("Use sidecars stored beside books."))
    local incoming_side, incoming_location = doc:findSidecarFile(src)
    check(not incoming_side or (incoming_location == "doc"
        and incoming_side == src:sub(1,-6)..".sdr/metadata.epub.lua"),
        _("This download uses a different reading data location."))
    local side, location = doc:findSidecarFile(dst)
    if filing then
        local incoming_dir = src:sub(1,-6)..".sdr"
        local mode = (lfs.symlinkattributes or lfs.attributes)(incoming_dir,"mode")
        check(not side and (not mode or mode == "directory")
            and (incoming_side or (not exists(incoming_dir.."/metadata.epub.lua")
                and not exists(incoming_dir.."/metadata.epub.lua.old"))),
            _("Check the reading data before filing this book."))
    end
    check(not side or (location == "doc" and side == dst:sub(1,-6)..".sdr/metadata.epub.lua"),
        _("This book uses a different reading data location."))
    check(side or not exists(dst:sub(1,-6)..".sdr/metadata.epub.lua.old"),
        _("Restore the missing reading data before updating."))
    local plugin = require("pluginloader"):getPluginInstance("readest")
    local store = plugin and plugin:getLibraryStore()
    check(store and store.db, _("Open the Readest library and sign in first."))
    return store, side, incoming_side
end

local function refresh(src, dst)
    local repo = require("lib/bookshelf_book_repository")
    local bim = require("bookinfomanager")
    local clean = true
    for _, path in ipairs({src, dst}) do
        if not repo.bimDelete(bim, path) then clean = false end
        repo.forgetBook(path)
        repo.invalidateProgressCache(path)
        require("lib/bookshelf_cover_disk_cache").drop(path)
        require("ui/widget/booklist").resetBookInfoCache(path)
    end
    repo.invalidateWalkCache()
    repo.invalidateLightMeta()
    repo.invalidateBookCache("readest-update")
    return clean
end

-- Keep the most recent entry. Avoid removeItem, which also deletes legacy metadata.
local function mergeHistory(src, dst)
    local history = require("readhistory")
    local i, j = history:getIndexByFile(src), history:getIndexByFile(dst)
    if not i then return end
    local original = history.hist[i]
    local duplicate = j and history.hist[j]
    if j then table.remove(history.hist, math.max(i, j)) end
    if not j or i < j then
        local entry = {}
        for k, v in pairs(original) do entry[k] = v end
        entry.file, entry.text = dst, dst:match("[^/]+$")
        history.hist[i] = entry
    end
    history:_flush()
    return function()
        if j and j > i then table.insert(history.hist, j, duplicate) end
        if j and j < i then table.insert(history.hist, i, original)
        else history.hist[i] = original end
        history:_flush()
    end
end

local function swap(ops, store, index)
    local moved, tx = 0, false
    local ok, err = pcall(function()
        store.db:exec("BEGIN IMMEDIATE")
        tx = true
        for i, op in ipairs(ops) do
            check(move(op[1],op[2]), _("File move failed."))
            moved = i
        end
        index()
        store.db:exec("COMMIT")
        tx = false
    end)
    if ok then return end
    if tx then pcall(store.db.exec,store.db,"ROLLBACK") end
    for i=moved,1,-1 do
        check(move(ops[i][2],ops[i][1]), _("Recovery required. Check the backup folder before continuing."))
    end
    error(err,0)
end

local function update(src, dst, use_incoming, filing)
    local store, side, incoming_side = context(src,dst,filing)
    if filing then use_incoming = incoming_side end
    validateZip(src)
    local newhash, oldhash = util.partialMD5(src), not filing and util.partialMD5(dst)
    check(newhash and (filing or (oldhash and newhash ~= oldhash)),
        _("No distinct Readest identity found. Both copies were kept."))
    local newrow = store:_getRowRaw(newhash)
    local oldrow = oldhash and store:_getRowRaw(oldhash)
    check(newrow and newrow.local_present == 1 and newrow.file_path == src and not newrow.deleted_at and newrow.title,
        _("Readest does not link this download to its current file. Rescan the library first."))
    local retire = oldrow and oldrow.local_present == 1 and oldrow.file_path == dst and not oldrow.deleted_at
    for _i, row in ipairs(store:listBooks({})) do
        if row.local_present == 1 and (row.file_path == src or row.file_path == dst) then
            check(row.hash == (row.file_path == src and newhash or oldhash),
                _("Another Readest entry uses this path. Review the library first."))
        end
    end
    -- Replacement renames the old EPUB on the same filesystem. Filing
    -- also copies the incoming EPUB. Reserve room for metadata and SQLite.
    local backups = require("lib/bookshelf_edition_backups")
    local needed = 8 * 1024 * 1024 + (filing and lfs.attributes(src, "size") or 0)
    if backups.hasSpace(needed) == false then error("bookshelf_no_space", 0) end
    local root = require("datastorage"):getSettingsDir() .. "/bookshelf/edition-backups"
    if not exists(root) then lfs.mkdir(root) end
    local dir = root .. "/" .. os.date("%Y%m%d-%H%M%S") .. "-" .. newhash:sub(1,8)
    check(lfs.mkdir(dir), _("Cannot create a new backup folder."))
    write(dir.."/paths.txt", (filing and "Destination: " or "Original: ")..dst.."\nDownload: "..src.."\nManaged: 1\n")
    local ops = {}
    if filing then
        local backup = dir.."/download.epub.bak"
        local input = check(io.open(src,"rb"), _("Cannot read the download."))
        local output = io.open(backup,"wb")
        local copied = output ~= nil
        while copied do
            local chunk = input:read(65536)
            if not chunk then break end
            copied = output:write(chunk)
        end
        input:close()
        local closed = output and output:close()
        check(copied and closed and lfs.attributes(backup,"size") == lfs.attributes(src,"size")
            and util.partialMD5(backup) == newhash, _("Could not verify recovery data."))
    else
        ops[1] = {dst,dir.."/original.epub.bak"}
    end
    ops[#ops+1] = {src,dst}
    local target_side = dst:sub(1,-6)..".sdr/metadata.epub.lua"
    local target_side_dir = dst:sub(1,-6)..".sdr"
    local made_target_side_dir = false
    local incoming_dir = src:sub(1,-6)..".sdr"
    if filing and exists(incoming_dir) then
        ops[#ops+1] = {incoming_dir,target_side_dir}
    end
    local data, data_path
    check(not use_incoming or incoming_side, _("Download progress unavailable."))
    if use_incoming then
        data_path = incoming_side
        local raw = check(util.readFromFile(data_path,"rb"), _("Cannot read download reading data."))
        data = require("docsettings").openSettingsFile(data_path).data
        check(data and data.doc_path == src and (not data.partial_md5_checksum
            or data.partial_md5_checksum == newhash) and util.readFromFile(data_path,"rb") == raw,
            _("Download reading data does not match this edition."))
    elseif side then
        data_path = side
        local raw = check(util.readFromFile(data_path,"rb"), _("Cannot read book settings."))
        data = require("docsettings").openSettingsFile(data_path).data
        check(data and data.doc_path == dst and (not data.partial_md5_checksum
            or data.partial_md5_checksum == oldhash) and util.readFromFile(data_path,"rb") == raw,
            _("Reading data does not match this edition."))
    end
    if data then
        local nextdata = {}
        for k,v in pairs(data) do nextdata[k]=v end
        nextdata.doc_path = dst
        nextdata.partial_md5_checksum = newhash
        nextdata.cache_file_path = nil
        if not filing then nextdata.doc_pages, nextdata.readest_sync = nil,nil end
        local bytes = "return "..require("dump")(nextdata,nil,true).."\n"
        check(loadstring(bytes), _("Cannot prepare reading data."))
        local stage = dir.."/updated-sidecar.bak"
        write(stage,bytes)
        if not filing and not exists(target_side_dir) then
            check(lfs.mkdir(target_side_dir), _("Cannot create book reading data folder."))
            made_target_side_dir = true
        end
        if side then
            ops[#ops+1] = {side,dir.."/metadata.epub.lua.bak"}
            if exists(side..".old") then ops[#ops+1]={side..".old",dir.."/metadata.epub.lua.old.bak"} end
        end
        if filing then
            ops[#ops+1] = {target_side,dir.."/metadata.epub.lua.bak"}
            if exists(incoming_side..".old") then
                ops[#ops+1] = {target_side..".old",dir.."/metadata.epub.lua.old.bak"}
            end
        elseif incoming_side then
            ops[#ops+1] = {src:sub(1,-6)..".sdr",dir.."/incoming.sdr.bak"}
        end
        ops[#ops+1] = {stage,target_side}
    elseif incoming_side then
        ops[#ops+1] = {src:sub(1,-6)..".sdr",dir.."/incoming.sdr.bak"}
    end
    local function link(row, path)
        store:upsertBook{hash=row.hash, title=row.title, file_path=path,
            local_present=path and 1 or 0, _clear_fields=not path and {"file_path"} or nil}
        local saved = store:_getRowRaw(row.hash)
        check(saved and saved.file_path == path and tonumber(saved.local_present)==(path and 1 or 0),
            _("Readest index verification failed."))
    end
    local swapped, swap_err = pcall(swap,ops,store,function()
        if retire then link(oldrow,nil) end
        link(newrow,dst)
    end)
    if not swapped then
        if made_target_side_dir then pcall(lfs.rmdir,target_side_dir) end
        error(swap_err,0)
    end
    -- Never report an already committed move as failed if housekeeping fails.
    local marked, complete = pcall(backups.markComplete, dir, newrow.title)
    if marked and complete then pcall(backups.prune) end
    local history_ok, restore = pcall(mergeHistory,src,dst)
    local ok, clean = pcall(refresh,src,dst)
    -- Immediate undo, before returning control to the reader. The new
    -- edition goes back to the Inbox and both sidecars regain their names.
    local function undo()
        local busy = require("lib/bookshelf_file_ops").inUsePaths()
        check(not busy[dst] and not exists(src) and util.partialMD5(dst)==newhash,
            _("Files changed. Restore from the backup folder instead."))
        if marked and complete then
            check(backups.markIncomplete(dir), _("Cannot protect the backup for Undo."))
        end
        local reverse = {}
        for i=#ops,1,-1 do reverse[#reverse+1]={ops[i][2],ops[i][1]} end
        swap(reverse,store,function()
            link(newrow,src)
            if retire then link(oldrow,dst) end
        end)
        if made_target_side_dir then pcall(lfs.rmdir,target_side_dir) end
        -- Filing copied a whole EPUB. After a successful undo the original
        -- is back in Inbox, so allow normal retention of that extra copy.
        if filing then
            local stage = dir.."/updated-sidecar.bak"
            if data and exists(stage) then os.remove(stage) end
            pcall(backups.markComplete, dir, newrow.title)
        end
        if history_ok and restore then pcall(restore) end
        pcall(refresh,src,dst)
    end
    return dir, undo, history_ok and ok and clean
end

function M.replace(src, dst, use_incoming)
    return update(src, dst, use_incoming, false)
end

function M.fileNew(src, dst)
    return update(src, dst, nil, true)
end
return M
