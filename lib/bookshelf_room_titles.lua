local Titles = {}

-- Compare a series stem before its volume so punctuation, zero padding
-- and subtitles do not split a run. Keep side-story collections separate.
function Titles.comparator(cachedTitleKey, cachedFilenameKey, natCmp, fallback)
    local keys = {}
    local function key(book)
        if keys[book] then return keys[book] end
        local title = cachedTitleKey(book) or cachedFilenameKey(book) or ""
        local base, number = title:match("^(.-)%f[%a]vol%.?%s*(%d+%.?%d*)")
        if not base then base, number = title:match("^(.-)%f[%a]volume%s*(%d+%.?%d*)") end
        local stem = (base or title):gsub("%(light novel%)", " ")
            :gsub("[%p%s]+", " "):gsub("^ ", ""):gsub(" $", "")
        keys[book] = { stem, tonumber(number) or -1 }
        return keys[book]
    end
    return function(a, b)
        local x, y = key(a), key(b)
        local order = natCmp(x[1], y[1])
        if order ~= 0 then return order end
        if x[2] ~= y[2] then return x[2] < y[2] and -1 or 1 end
        return fallback(a, b)
    end
end

-- A narrow spine often clips a trailing volume. Only move an explicit
-- volume marker, never a filename's Calibre ID or a number in a title.
function Titles.volumeFirst(title)
    if type(title) ~= "string" then return title end
    local a, b, number = title:find("%f[%a][Vv][Oo][Ll]%.?%s+(%d+%.?%d*)%f[%D]")
    if not a then
        a, b, number = title:find("%f[%a][Vv][Oo][Ll][Uu][Mm][Ee]%s+(%d+%.?%d*)%f[%D]")
    end
    if not a or a == 1 or title:sub(b+1,b+1):match("[%a%-/]") then return title end
    local before = title:sub(1, a - 1):gsub("[,%s%-]+$", "")
    if before == "" then return title end
    return "Vol. " .. number .. "  /  " .. before .. title:sub(b + 1)
end

function Titles.appendGenre(t, trimmed)
    -- Serial exports commonly concatenate tags. Leave C# and
    -- other ordinary labels alone. Ignore the exporter credit.
    if trimmed:match("^#.+#") then
        for tag in trimmed:gmatch("[^#]+") do
            tag = tag:match("^%s*(.-)%s*$")
            if tag ~= "" then t[#t + 1] = tag end
        end
    elseif trimmed ~= "" and not trimmed:match("^Translated by Ebook Translator: https?://") then
        t[#t + 1] = trimmed
    end
end

return Titles
