-- The ground data's strings kept compressed (NavGround.lua's piece): a stretch reads the same as from the plain string,
-- within a block and across several, with more blocks than are kept.
local NG = addon.NavGround
local plain, n = {}, 0
for i = 1, 5000 do plain[i] = string.char((i * 7 + math.floor(i / 13)) % 256) end
plain = table.concat(plain)
local size = 64
local z = { size = size, bytes = #plain }
for at = 1, #plain, size do z[#z + 1] = "@" .. plain:sub(at, at + size - 1) end

local real, kept = C_EncodingUtil, NG.BLOCK_BYTES
C_EncodingUtil = { DecompressString = function(s) n = n + 1; return s:sub(2) end }
NG.BLOCK_BYTES = 20 * size

local function same(from, to)
    local s, o = NG.Piece(z, from, to)
    local p, po = NG.Piece(plain, from, to)
    return s:sub(o + 1, o + to - from) == p:sub(po + 1, po + to - from) and #s >= o + to - from
end
local ok = true
for from = 0, #plain - 1, 11 do
    for _, len in ipairs({ 1, 6, 64, 65, 200 }) do
        if from + len <= #plain then ok = ok and same(from, from + len) end
    end
end
check(ok, "every stretch reads as in the plain string")
check(same(0, #plain), "and the whole string")
check(same(#plain - 3, #plain), "and its last bytes")

NG:Trim()
n = 0
NG.Piece(z, 0, 4)
NG.Piece(z, 8, 12)
check(n == 1, "a block is unpacked once while it's kept")
NG:Trim()
NG.Piece(z, 0, 4)
check(n == 2, "and again after Trim")
C_EncodingUtil, NG.BLOCK_BYTES = real, kept
NG:Trim()
