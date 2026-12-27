local loaded = package.loaded
local function noop() end
local widget = { new = function(_, o)
    o.getSize = function() return {w=100,h=60} end
    o.copy = function(self) return self end
    return o
end }
for _, name in ipairs({"ui/geometry","ui/gesturerange","ui/widget/horizontalgroup",
        "ui/widget/verticalgroup","ui/widget/verticalspan","ui/widget/horizontalspan",
        "ui/widget/overlapgroup","lib/bookshelf_colour_text"}) do loaded[name] = widget end
for _, name in ipairs({"input","frame","center","left","bottom"}) do
    loaded["ui/widget/container/"..name.."container"] = widget
end
loaded["lib/bookshelf_i18n"] = { gettext=function(s) return s end }
loaded["ffi/blitbuffer"] = { ColorRGB32=noop }
loaded["ui/font"] = { getFace=noop }
loaded["lib/bookshelf_home_dir"] = { get=function() return "/books" end }
local waiting, tapped, row, pinned
loaded["logger"] = {}
loaded["lib/bookshelf_settings_store"] = {read=function() return pinned end}
local books = {{filepath="/books/Web Novels/A.epub"}}
for i=8,1,-1 do books[#books+1]={filepath="/books/Example Series/Example Series, Vol. "..i.." - Author.epub"} end
local history = {hist={
    {file="/books/Inbox/sub/book.epub"}, {file="/gone"}, {file=books[2].filepath,dim=true},
    {file=books[4].filepath}, {file=books[4].filepath}, {file=books[1].filepath},
    {file=books[8].filepath}, {file=books[3].filepath}, {file=books[9].filepath},
}}
loaded["readhistory"]=history
loaded["libs/libkoreader-lfs"]={attributes=function(path)
    if path~="/gone" then return "file" end
end, symlinkattributes=function(path)
    if path == "/books/Link" then return "link" end
    if path == "/books/Example Series" or path == "/books/Web Novels" or path == "/books/Inbox"
            or path == "/books/nested/Folder" or path == "/elsewhere/Folder" then
        return "directory"
    end
end}
loaded["lib/bookshelf_book_repository"] = {
    getBySource=function() return books end,
    buildBookMeta=function(p) return {filepath=p} end,
}
loaded["lib/bookshelf_start_menu_modules"] = {get=function()
    return {title="Readest Inbox",inspect=function() return "Inbox","Review",waiting end,
        on_tap=function(ctx) tapped=ctx.bw end}
end}
loaded["lib/bookshelf_shelf_row"] = {new=function(opts)
    row=opts
    return {slot_w=200,slot_gap=10,cover_w=200,cover_h=300}
end}
local bw={width=1264,height=1680,_hero_dims={},_shelfCallbacks=function() return {} end,
    _attachTopPanel=noop,_kickOffMissingMetaExtraction=noop,_buildFooterRow=noop,
    _selectChip=function(_,key) tapped=key end,
    _expandFolder=function(_,f) tapped=f.path end,_openBook=function(_,b) tapped=b.filepath end}
local room=dofile("lib/bookshelf_reading_room.lua")
local function build(n)
    waiting=n
    assert(room.build(bw,{}, {hero={},chips={},width=1192,pad=36,header_h=585,footer_h=80}))
    return bw._hero_parent
end
local body=build(1)
body[5]:onTap()
assert(tapped==bw and not row.in_series and row.show_titles)
assert(row.n_slots==4 and #row.items==4)
for i,k in ipairs({4,1,8,3}) do assert(row.items[i].filepath==books[k].filepath) end
body[#body-1]:onTap()
assert(tapped=="recent")
row.on_book_tap(row.items[1])
assert(tapped==books[4].filepath)
body=build(0)
body[6][1]:onTap()
assert(tapped=="/books/Web Novels")
body[6][3]:onTap()
assert(tapped=="/books/Example Series")
history.hist={}
body=build(0)
assert(#bw._page_items==0 and body[#body][1].text:find("No recent reads"))
print("Home alert, shortcuts, recent history, taps and empty state passed")

-- Manual pins retain their order, ignore missing/unsafe paths, and remain
-- visible while the Inbox alert is shown.
local resolve = require("lib/bookshelf_folder_manager").resolveShortcuts
assert(resolve(nil, "/books") == nil)
assert(#resolve({}, "/books") == 0)
pinned = {
    "/books/Example Series", "/books/Inbox", "/books/Example Series", "/books/Missing",
    "/books/Link", "/elsewhere/Folder", "/books/nested/Folder", "/books/Web Novels",
}
local chosen = resolve(pinned, "/books")
assert(#chosen == 2 and chosen[1] == "/books/Example Series" and chosen[2] == "/books/Web Novels")
body = build(1)
body[8][1]:onTap()
assert(tapped == "/books/Example Series")
body[8][3]:onTap()
assert(tapped == "/books/Web Novels")
pinned = {}
body = build(0)
assert(body[5][1][1][1].text == "Recently opened")
print("Manual pins, protected paths and Home layout passed")
