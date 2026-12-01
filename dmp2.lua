--[[=========================================================
  DMP v4.1  |  Draw My Prompt - Image To Canvas
  Fix : truncated PNG tolerated + 4 download sources + deep scan
=========================================================]]

local VERSION = "4.1"
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local AssetService = game:GetService("AssetService")
local LP = Players.LocalPlayer
local PG = LP:WaitForChild("PlayerGui")

--=========================================================
-- 1) REMOTE / CODEC
--=========================================================
local function findPath(root, path)
	local cur = root
	for seg in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(seg) end
	return cur
end

local draft
for _, d in ipairs(RS:GetDescendants()) do
	if d.Name == "DraftDrawing" and d:IsA("RemoteEvent") then draft = d break end
end

local codec
for _, p in ipairs({ "GameShared.DrawingCodec", "GalleryShared.DrawingCodec" }) do
	local m = findPath(RS, p)
	if m and m:IsA("ModuleScript") then
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then codec = res break end
	end
end

local CW, CH = 720, 516
if codec then
	if type(codec.Width) == "number" then CW = codec.Width end
	if type(codec.Height) == "number" then CH = codec.Height end
end

local blankBase
if codec and codec.Blank then
	local ok, b = pcall(codec.Blank)
	if ok and type(b) == "table" then
		blankBase = b
		CW = tonumber(b.width) or CW
		CH = tonumber(b.height) or CH
	end
end

local function newDrawing(cmds)
	local d = {}
	if blankBase then
		for k, v in pairs(blankBase) do
			if k ~= "commands" then d[k] = v end
		end
	end
	d.v, d.px, d.width, d.height = 1, 1, CW, CH
	d.commands = cmds
	return d
end

local live = nil
if codec and codec.Pack and hookfunction then
	pcall(function()
		local old = codec.Pack
		if clonefunction then
			local okc, cl = pcall(clonefunction, old)
			if okc then old = cl end
		end
		hookfunction(codec.Pack, function(d, ...)
			if type(d) == "table" and type(d.commands) == "table" then live = d end
			return old(d, ...)
		end)
	end)
end

local learned = { tag = "draft", n = 2 }
if draft and hookfunction then
	pcall(function()
		local old = draft.FireServer
		if clonefunction then
			local okc, cl = pcall(clonefunction, old)
			if okc then old = cl end
		end
		hookfunction(draft.FireServer, function(self, ...)
			local a = table.pack(...)
			if typeof(a[1]) == "string" then learned.tag = a[1] end
			if type(a[2]) == "number" then learned.n = a[2] end
			return old(self, ...)
		end)
	end)
end

--=========================================================
-- 2) DEEP CANVAS SCAN  (EditableImage is not in PlayerGui)
--=========================================================
local function collectContainers()
	local list = { PG }
	local extra = { "Workspace", "ReplicatedStorage", "Lighting", "ReplicatedFirst" }
	for _, n in ipairs(extra) do
		local ok, s = pcall(function() return game:GetService(n) end)
		if ok and s then list[#list + 1] = s end
	end
	return list
end

local function scanEditable()
	local best, bestArea = nil, 0
	for _, root in ipairs(collectContainers()) do
		local ok, list = pcall(function() return root:GetDescendants() end)
		if ok then
			for _, d in ipairs(list) do
				local okIs, isEd = pcall(function() return d:IsA("EditableImage") end)
				if okIs and isEd then
					local okS, sz = pcall(function() return d.Size end)
					if okS and sz and sz.X > 1 and sz.Y > 1 then
						local area = sz.X * sz.Y
						if area > bestArea then best, bestArea = d, area end
					end
				end
			end
		end
		task.wait()
	end
	return best
end

local function openCanvas()
	local ed = scanEditable()
	if not ed then return nil end
	local okS, sz = pcall(function() return ed.Size end)
	if not okS or not sz then return nil end
	local w, h = math.floor(sz.X), math.floor(sz.Y)
	if w < 4 or h < 4 or w > 2048 or h > 2048 then return nil end
	local okB, buf = pcall(function() return ed:ReadPixelsBuffer(Vector2.zero, Vector2.new(w, h)) end)
	if not okB or typeof(buf) ~= "buffer" then return nil end
	return ed, w, h, buf
end

local function commit(ed, w, h, buf)
	local ok, err = pcall(function()
		ed:WritePixelsBuffer(Vector2.zero, Vector2.new(w, h), buf)
	end)
	return ok, err
end

local function paintImage(img)
	local ed, w, h, buf = openCanvas()
	if not ed then return false, "no local canvas" end
	for y = 0, h - 1 do
		local sy = math.floor(y * img.h / h)
		if sy > img.h - 1 then sy = img.h - 1 end
		local base = y * w * 4
		for x = 0, w - 1 do
			local sx = math.floor(x * img.w / w)
			if sx > img.w - 1 then sx = img.w - 1 end
			local r, g, b, a = img.get(sx, sy)
			local i = base + x * 4
			buffer.writeu8(buf, i, r)
			buffer.writeu8(buf, i + 1, g)
			buffer.writeu8(buf, i + 2, b)
			buffer.writeu8(buf, i + 3, a)
		end
		if y % 48 == 0 then task.wait() end
	end
	local ok, err = commit(ed, w, h, buf)
	return ok, err, w, h
end

local function paintTestLine()
	local ed, w, h, buf = openCanvas()
	if not ed then return false, "no local canvas" end
	local y0 = math.floor(h * 0.5)
	local thick = math.max(2, math.floor(h * 0.05))
	for dy = -thick, thick do
		local y = y0 + dy
		if y >= 0 and y < h then
			for x = math.floor(w * 0.15), math.floor(w * 0.85) do
				local i = (y * w + x) * 4
				buffer.writeu8(buf, i, 255)
				buffer.writeu8(buf, i + 1, 40)
				buffer.writeu8(buf, i + 2, 40)
				buffer.writeu8(buf, i + 3, 255)
			end
		end
		if dy % 16 == 0 then task.wait() end
	end
	local ok, err = commit(ed, w, h, buf)
	return ok, err, w, h
end

--=========================================================
-- 3) HTTP
--=========================================================
local function urlEncode(s)
	return (string.gsub(tostring(s), "([^%w%-%._~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

local function httpBody(url)
	local headers = {
		["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
		["Accept"] = "image/png,image/*;q=0.8,*/*;q=0.5",
	}
	local fn = (syn and syn.request) or (http and http.request) or request
	if fn then
		local ok, res = pcall(fn, { Url = url, Method = "GET", Headers = headers, Compress = false })
		if ok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then
			return res.Body
		end
	end
	local ok2, b = pcall(function() return game:HttpGetAsync(url) end)
	if ok2 and type(b) == "string" and #b > 0 then return b end
	return nil
end

--=========================================================
-- 4) LENIENT INFLATE  (never hangs, accepts partial data)
--=========================================================
local LBASE  = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local LEXTRA = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local DBASE  = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local DEXTRA = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
local OUT_CAP = 1400000

local function inflate(data)
	local pos, bitbuf, bitcnt = 1, 0, 0
	local dataLen = #data
	local eof = false

	local function bits(k)
		local v = 0
		for i = 0, k - 1 do
			if bitcnt == 0 then
				if pos > dataLen then eof = true; return v end
				bitbuf = string.byte(data, pos)
				pos = pos + 1
				bitcnt = 8
			end
			v = v + (bitbuf % 2) * 2 ^ i
			bitbuf = (bitbuf - bitbuf % 2) / 2
			bitcnt = bitcnt - 1
		end
		return v
	end

	local out, op = {}, 0
	local function put(byte)
		op = op + 1
		if op > OUT_CAP then eof = true; return end
		out[op] = byte
	end

	local function buildTree(lengths, count)
		local cnt = {}
		for i = 1, 15 do cnt[i] = 0 end
		for i = 1, count do
			local l = lengths[i] or 0
			if l > 0 then cnt[l] = cnt[l] + 1 end
		end
		local offs = { [1] = 0 }
		for i = 1, 15 do offs[i + 1] = offs[i] + cnt[i] end
		local cur = {}
		for i = 1, 16 do cur[i] = offs[i] end
		local syms = {}
		for i = 1, count do
			local l = lengths[i] or 0
			if l > 0 then
				syms[cur[l] + 1] = i - 1
				cur[l] = cur[l] + 1
			end
		end
		return cnt, syms
	end

	local function decode(cnt, syms)
		local code, first, index = 0, 0, 0
		for len = 1, 15 do
			code = code * 2 + bits(1)
			if eof then return nil end
			local c = cnt[len]
			if c > 0 and code - first < c then
				local s = syms[index + code - first + 1]
				if s == nil then return nil end
				return s
			end
			index = index + c
			first = (first + c) * 2
		end
		return nil
	end

	local litLen = {}
	for i = 1, 144 do litLen[i] = 8 end
	for i = 145, 256 do litLen[i] = 9 end
	for i = 257, 280 do litLen[i] = 7 end
	for i = 281, 288 do litLen[i] = 8 end
	local fLitC, fLitS = buildTree(litLen, 288)
	local distLen = {}
	for i = 1, 32 do distLen[i] = 5 end
	local fDstC, fDstS = buildTree(distLen, 32)

	local last = 0
	repeat
		last = bits(1)
		if eof then break end
		local btype = bits(2)
		if eof then break end

		if btype == 0 then
			bitcnt, bitbuf = 0, 0
			if pos + 3 > dataLen then eof = true; break end
			local lo = string.byte(data, pos) or 0
			local hi = string.byte(data, pos + 1) or 0
			local ln = lo + hi * 256
			pos = pos + 4
			local avail = dataLen - pos + 1
			if avail < ln then
				for _ = 1, avail do put(string.byte(data, pos)); pos = pos + 1 end
				eof = true
				break
			end
			for _ = 1, ln do put(string.byte(data, pos)); pos = pos + 1 end
		else
			local lc, ls, dc, ds
			if btype == 1 then
				lc, ls, dc, ds = fLitC, fLitS, fDstC, fDstS
			elseif btype == 2 then
				local hlit = bits(5) + 257
				local hdist = bits(5) + 1
				local hclen = bits(4) + 4
				if eof then break end
				local order = {17,18,19,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,16}
				local cl = {}
				for i = 1, 19 do cl[i] = 0 end
				for i = 1, hclen do cl[order[i] + 1] = bits(3) end
				if eof then break end
				local cc, cs = buildTree(cl, 19)
				local lens, total, i = {}, hlit + hdist, 1
				while i <= total do
					local s = decode(cc, cs)
					if s == nil then eof = true; break end
					if s < 16 then lens[i] = s; i = i + 1
					elseif s == 16 then
						local pv = lens[i - 1] or 0
						for _ = 1, 3 + bits(2) do lens[i] = pv; i = i + 1 end
					elseif s == 17 then
						for _ = 1, 3 + bits(3) do lens[i] = 0; i = i + 1 end
					else
						for _ = 1, 11 + bits(7) do lens[i] = 0; i = i + 1 end
					end
					if i > total + 32 then eof = true; break end
				end
				if eof then break end
				local a, b = {}, {}
				for j = 1, hlit do a[j] = lens[j] or 0 end
				for j = 1, hdist do b[j] = lens[hlit + j] or 0 end
				lc, ls = buildTree(a, hlit)
				dc, ds = buildTree(b, hdist)
			else
				eof = true; break
			end

			while true do
				local s = decode(lc, ls)
				if s == nil then eof = true; break end
				if s < 256 then
					put(s)
				elseif s == 256 then
					break
				else
					local li = s - 256
					if li < 1 or li > 29 then eof = true; break end
					local ln = LBASE[li] + bits(LEXTRA[li])
					local dsym = decode(dc, ds)
					if dsym == nil then eof = true; break end
					local di = dsym + 1
					if di < 1 or di > 30 then eof = true; break end
					local dist = DBASE[di] + bits(DEXTRA[di])
					if dist > op or dist < 1 then eof = true; break end
					local start = op - dist + 1
					for k = 0, ln - 1 do put(out[start + k] or 0) end
				end
			end
		end
	until last == 1 or eof

	local parts, buf, bi = {}, {}, 0
	for i = 1, op do
		bi = bi + 1
		buf[bi] = string.char(out[i])
		if bi >= 4096 then parts[#parts + 1] = table.concat(buf); buf, bi = {}, 0 end
	end
	if bi > 0 then parts[#parts + 1] = table.concat(buf) end
	return table.concat(parts), op
end

--=========================================================
-- 5) PNG  (validates, tolerates partial rows)
--=========================================================
local function pngLooksOk(bytes)
	if type(bytes) ~= "string" or #bytes < 40 then return false end
	if string.sub(bytes, 1, 8) ~= "\137PNG\r\n\26\n" then return false end
	local hasIdat = string.find(bytes, "IDAT", 9, true)
	local hasIend = string.find(bytes, "IEND", 9, true)
	return hasIdat ~= nil and hasIend ~= nil
end

local function decodePNG(bytes)
	if type(bytes) ~= "string" or #bytes < 40 then return nil, "too small" end
	if #bytes > 4000000 then return nil, "payload too big" end
	if string.sub(bytes, 1, 8) ~= "\137PNG\r\n\26\n" then return nil, "not PNG" end

	local pos, W, H, depth, ctype, interlace = 9, 0, 0, 8, 6, 0
	local idat, pal, trns = {}, nil, nil
	local guard = 0

	while pos + 8 <= #bytes and guard < 400 do
		guard = guard + 1
		local okU, len = pcall(string.unpack, ">I4", bytes, pos)
		if not okU or type(len) ~= "number" or len < 0 or len > 4000000 then break end
		local tag = string.sub(bytes, pos + 4, pos + 7)
		local body = string.sub(bytes, pos + 8, pos + 8 + len - 1)
		if tag == "IHDR" then
			local okA, w = pcall(string.unpack, ">I4", body, 1)
			local okB, h = pcall(string.unpack, ">I4", body, 5)
			if okA and okB then W, H = w, h end
			depth = string.byte(body, 9) or 8
			ctype = string.byte(body, 10) or 6
			interlace = string.byte(body, 13) or 0
		elseif tag == "PLTE" then pal = body
		elseif tag == "tRNS" then trns = body
		elseif tag == "IDAT" then idat[#idat + 1] = body
		elseif tag == "IEND" then break end
		pos = pos + 12 + len
	end

	if W < 1 or H < 1 or W > 4096 or H > 4096 then return nil, "bad size" end
	if interlace ~= 0 then return nil, "interlaced" end
	if depth ~= 8 then return nil, "depth " .. tostring(depth) end
	if #idat == 0 then return nil, "no IDAT" end

	local ch = ({ [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 })[ctype]
	if not ch then return nil, "color type " .. tostring(ctype) end

	local raw = inflate(table.concat(idat))
	local stride = W * ch
	local need = (stride + 1) * H

	if #raw < (stride + 1) then return nil, "no image data" end
	local partial = #raw < need

	local prev = {}
	for i = 1, stride do prev[i] = 0 end
	local rows, p = {}, 1
	local gotRows = 0

	for y = 0, H - 1 do
		if p > #raw then break end
		local f = string.byte(raw, p) or 0
		p = p + 1
		local row = {}
		local complete = true
		for i = 1, stride do
			local b = string.byte(raw, p + i - 1)
			if not b then complete = false; b = 0 end
			row[i] = b
		end
		p = p + stride
		if f == 1 then
			for i = ch + 1, stride do row[i] = (row[i] + row[i - ch]) % 256 end
		elseif f == 2 then
			for i = 1, stride do row[i] = (row[i] + prev[i]) % 256 end
		elseif f == 3 then
			for i = 1, stride do
				local a = (i > ch) and row[i - ch] or 0
				row[i] = (row[i] + math.floor((a + prev[i]) / 2)) % 256
			end
		elseif f == 4 then
			for i = 1, stride do
				local a = (i > ch) and row[i - ch] or 0
				local b2 = prev[i]
				local c = (i > ch) and prev[i - ch] or 0
				local q = a + b2 - c
				local pa, pb, pc = math.abs(q - a), math.abs(q - b2), math.abs(q - c)
				local pr = (pa <= pb and pa <= pc) and a or ((pb <= pc) and b2 or c)
				row[i] = (row[i] + pr) % 256
			end
		end
		prev = row
		rows[y] = row
		gotRows = gotRows + 1
		if not complete then break end
		if y % 128 == 0 then task.wait() end
	end

	if gotRows < 1 then return nil, "empty rows" end
	local realH = gotRows

	local function sample(x, y)
		if y >= realH then y = realH - 1 end
		local row = rows[y]
		if not row then return 0, 0, 0, 0 end
		if ctype == 6 then
			local i = x * 4 + 1
			return row[i] or 0, row[i + 1] or 0, row[i + 2] or 0, row[i + 3] or 255
		elseif ctype == 2 then
			local i = x * 3 + 1
			return row[i] or 0, row[i + 1] or 0, row[i + 2] or 0, 255
		elseif ctype == 0 then
			local v = row[x + 1] or 0
			return v, v, v, 255
		elseif ctype == 4 then
			local i = x * 2 + 1
			local v = row[i] or 0
			return v, v, v, row[i + 1] or 255
		end
		local idx = row[x + 1] or 0
		return string.byte(pal or "", idx * 3 + 1) or 0,
			string.byte(pal or "", idx * 3 + 2) or 0,
			string.byte(pal or "", idx * 3 + 3) or 0,
			trns and (string.byte(trns, idx + 1) or 255) or 255
	end

	return { w = W, h = realH, get = sample, partial = partial }
end

--=========================================================
-- 6) LOADERS
--=========================================================
local function fromRobloxAsset(uri)
	local ok, ed = pcall(function()
		return AssetService:CreateEditableImageAsync(Content.fromUri(uri))
	end)
	if not ok or not ed then return nil, "roblox load failed" end
	local okS, sz = pcall(function() return ed.Size end)
	if not okS or not sz or sz.X < 1 or sz.Y < 1 then return nil, "empty" end
	local w, h = math.floor(sz.X), math.floor(sz.Y)
	local okB, buf = pcall(function() return ed:ReadPixelsBuffer(Vector2.zero, Vector2.new(w, h)) end)
	if not okB or typeof(buf) ~= "buffer" then return nil, "read failed" end
	return {
		w = w, h = h,
		get = function(x, y)
			local i = (y * w + x) * 4
			return buffer.readu8(buf, i), buffer.readu8(buf, i + 1),
				buffer.readu8(buf, i + 2), buffer.readu8(buf, i + 3)
		end,
	}
end

local function sourcesFor(url, w, h)
	local e = urlEncode(url)
	return {
		("https://wsrv.nl/?url=%s&output=png&w=%d&h=%d&fit=inside&il"):format(e, w, h),
		("https://images.weserv.nl/?url=%s&output=png&w=%d&h=%d&fit=inside&il"):format(e, w, h),
		("https://wsrv.nl/?url=%s&output=png"):format(e),
		("https://api.allorigins.win/raw?url=%s"):format(e),
	}
end

local function fromURL(url, report)
	local tries = {
		{ w = 64, h = 48 },
		{ w = 48, h = 36 },
		{ w = 96, h = 72 },
	}
	local lastErr = "no source answered"

	for t, size in ipairs(tries) do
		local list = sourcesFor(url, size.w, size.h)
		for i, u in ipairs(list) do
			report(("try %d.%d (%dx%d)"):format(t, i, size.w, size.h))
			task.wait(0.05)
			local body = httpBody(u)
			if body then
				if pngLooksOk(body) then
					local okD, img, derr = pcall(decodePNG, body)
					if okD and img then return img end
					lastErr = "decode: " .. tostring(okD and derr or img)
				else
					lastErr = "incomplete payload (" .. #body .. "b)"
				end
			else
				lastErr = "no response"
			end
		end
	end
	return nil, lastErr
end

--=========================================================
-- 7) STROKES
--=========================================================
local function quant(v)
	local q = math.floor(v / 64) * 64 + 32
	if q > 255 then q = 255 end
	if q < 0 then q = 0 end
	return q
end

local function buildCommands(img, cols, rows, skipWhite)
	local cw, chh = CW / cols, CH / rows
	local cmds = {}
	for gy = 0, rows - 1 do
		local sy = math.floor((gy + 0.5) * img.h / rows)
		if sy > img.h - 1 then sy = img.h - 1 end
		local line = {}
		for gx = 0, cols - 1 do
			local sx = math.floor((gx + 0.5) * img.w / cols)
			if sx > img.w - 1 then sx = img.w - 1 end
			local r, g, b, a = img.get(sx, sy)
			local keep = (a == nil or a >= 40)
			if keep then
				r, g, b = quant(r), quant(g), quant(b)
				if skipWhite and r > 205 and g > 205 and b > 205 then keep = false end
			end
			line[gx] = keep and { r, g, b } or false
		end
		local y = (gy + 0.5) * chh
		local gx = 0
		while gx < cols do
			local c = line[gx]
			if not c then
				gx = gx + 1
			else
				local first = gx
				while gx + 1 < cols do
					local nx = line[gx + 1]
					if nx and nx[1] == c[1] and nx[2] == c[2] and nx[3] == c[3] then
						gx = gx + 1
					else
						break
					end
				end
				local x1 = (first + 0.5) * cw
				local x2 = (gx + 0.5) * cw
				if x2 - x1 < 0.6 then x2 = x1 + 0.6 end
				cmds[#cmds + 1] = {
					kind = "stroke", layer = 1, erase = false,
					color = { c[1], c[2], c[3] },
					opacity = 1, size = math.max(1, chh),
					length = x2 - x1,
					points = { x1, y, x2, y },
					widths = { 115, 115 },
				}
				gx = gx + 1
			end
		end
		if gy % 16 == 0 then task.wait() end
	end
	return cmds
end

local function limits()
	local mc, mb = 400, math.huge
	if codec then
		mc = tonumber(codec.MaxCommands) or mc
		mb = tonumber(codec.MaxBytes) or mb
	end
	return mc, mb
end

local function packCmds(cmds)
	local d = newDrawing(cmds)
	if codec and codec.Validate then
		local okv, rv = pcall(codec.Validate, d)
		if okv and rv == false then return nil, "validate" end
	end
	if not (codec and codec.Pack) then return nil, "no codec" end
	local okp, packed = pcall(codec.Pack, d)
	if not okp or typeof(packed) ~= "buffer" then return nil, "pack" end
	return packed, nil, d
end

local function fit(img, detail, skipWhite)
	local maxC, maxB = limits()
	local cols = math.clamp(math.floor(detail), 8, 140)
	local last
	for _ = 1, 7 do
		local rows = math.max(2, math.floor(cols * CH / CW + 0.5))
		local cmds = buildCommands(img, cols, rows, skipWhite)
		if #cmds > 0 then
			local packed, err, d = packCmds(cmds)
			if packed then
				last = { cols = cols, rows = rows, cmds = #cmds, bytes = buffer.len(packed) }
				if #cmds <= maxC and last.bytes <= maxB then return d, packed, last end
			end
		end
		cols = math.max(8, math.floor(cols * 0.72))
	end
	return nil, nil, last
end

local function sendRemote(drawing, packed)
	if not draft then return false, "no remote" end
	if live and live ~= drawing and type(live.commands) == "table" then
		local arr = {}
		for i = 1, #drawing.commands do arr[i] = drawing.commands[i] end
		live.commands = arr
		live.width, live.height = CW, CH
	end
	local ok, err = pcall(function()
		draft:FireServer(learned.tag, learned.n, packed)
	end)
	if not ok then return false, tostring(err) end
	return true
end

--=========================================================
-- 8) UI
--=========================================================
local gui
do
	local ok, cg = pcall(function() return game:GetService("CoreGui") end)
	local host = ok and cg or PG
	local old = host:FindFirstChild("DMP_GUI")
	if old then old:Destroy() end
	gui = Instance.new("ScreenGui")
	gui.Name = "DMP_GUI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = host
end

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(304, 220)
main.Position = UDim2.new(0, 20, 0, 90)
main.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui
Instance.new("UICorner", main).CornerRadius = UDim.new(0, 10)
local st = Instance.new("UIStroke")
st.Color = Color3.fromRGB(70, 70, 82)
st.Parent = main

local header = Instance.new("TextLabel")
header.Size = UDim2.new(1, 0, 0, 30)
header.BackgroundColor3 = Color3.fromRGB(32, 32, 40)
header.BorderSizePixel = 0
header.Text = "  DMP v" .. VERSION .. "   |   Image To Canvas"
header.TextColor3 = Color3.fromRGB(235, 235, 245)
header.Font = Enum.Font.GothamBold
header.TextSize = 13
header.TextXAlignment = Enum.TextXAlignment.Left
header.Parent = main
Instance.new("UICorner", header).CornerRadius = UDim.new(0, 10)

local dragging, ds, sp = false, nil, nil
header.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
		dragging, ds, sp = true, i.Position, main.Position
	end
end)
header.InputEnded:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)
UIS.InputChanged:Connect(function(i)
	if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
		local d = i.Position - ds
		main.Position = UDim2.new(sp.X.Scale, sp.X.Offset + d.X, sp.Y.Scale, sp.Y.Offset + d.Y)
	end
end)

local urlBox = Instance.new("TextBox")
urlBox.Size = UDim2.new(1, -20, 0, 30)
urlBox.Position = UDim2.new(0, 10, 0, 36)
urlBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
urlBox.BorderSizePixel = 0
urlBox.PlaceholderText = "Image URL  or  Roblox asset id"
urlBox.ClearTextOnFocus = false
urlBox.TextColor3 = Color3.fromRGB(235, 235, 245)
urlBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 135)
urlBox.Font = Enum.Font.Gotham
urlBox.TextSize = 11
urlBox.TextXAlignment = Enum.TextXAlignment.Left
urlBox.Parent = main
Instance.new("UICorner", urlBox).CornerRadius = UDim.new(0, 6)
local up = Instance.new("UIPadding", urlBox)
up.PaddingLeft = UDim.new(0, 8)

local detailBox = Instance.new("TextBox")
detailBox.Size = UDim2.fromOffset(58, 26)
detailBox.Position = UDim2.new(0, 10, 0, 74)
detailBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
detailBox.BorderSizePixel = 0
detailBox.Text = "44"
detailBox.TextColor3 = Color3.fromRGB(235, 235, 245)
detailBox.Font = Enum.Font.GothamBold
detailBox.TextSize = 12
detailBox.Parent = main
Instance.new("UICorner", detailBox).CornerRadius = UDim.new(0, 6)

local dLbl = Instance.new("TextLabel")
dLbl.Size = UDim2.fromOffset(116, 26)
dLbl.Position = UDim2.new(0, 74, 0, 74)
dLbl.BackgroundTransparency = 1
dLbl.Text = "Detail (columns)"
dLbl.TextColor3 = Color3.fromRGB(150, 150, 165)
dLbl.Font = Enum.Font.Gotham
dLbl.TextSize = 11
dLbl.TextXAlignment = Enum.TextXAlignment.Left
dLbl.Parent = main

local skipBtn = Instance.new("TextButton")
skipBtn.Size = UDim2.fromOffset(96, 26)
skipBtn.Position = UDim2.new(1, -106, 0, 74)
skipBtn.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
skipBtn.BorderSizePixel = 0
skipBtn.Text = "Skip white: ON"
skipBtn.TextColor3 = Color3.fromRGB(120, 220, 160)
skipBtn.Font = Enum.Font.Gotham
skipBtn.TextSize = 11
skipBtn.Parent = main
Instance.new("UICorner", skipBtn).CornerRadius = UDim.new(0, 6)
local skipWhite = true
skipBtn.MouseButton1Click:Connect(function()
	skipWhite = not skipWhite
	skipBtn.Text = "Skip white: " .. (skipWhite and "ON" or "OFF")
	skipBtn.TextColor3 = skipWhite and Color3.fromRGB(120, 220, 160) or Color3.fromRGB(160, 160, 175)
end)

local function mkBtn(text, x, w, col)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(w, -6, 0, 32)
	b.Position = UDim2.new(x, 8, 0, 108)
	b.BackgroundColor3 = col
	b.BorderSizePixel = 0
	b.Text = text
	b.TextColor3 = Color3.fromRGB(240, 240, 250)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	b.Parent = main
	Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
	return b
end

local printBtn = mkBtn("PRINT DATA", 0, 0.34, Color3.fromRGB(58, 84, 128))
local testBtn  = mkBtn("TEST DOT",   0.34, 0.3, Color3.fromRGB(84, 70, 120))
local drawBtn  = mkBtn("DRAW",       0.64, 0.36, Color3.fromRGB(40, 130, 76))

local logLbl = Instance.new("TextLabel")
logLbl.Size = UDim2.new(1, -20, 0, 64)
logLbl.Position = UDim2.new(0, 10, 0, 146)
logLbl.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
logLbl.BorderSizePixel = 0
logLbl.Text = "Ready."
logLbl.TextColor3 = Color3.fromRGB(160, 200, 255)
logLbl.Font = Enum.Font.Code
logLbl.TextSize = 11
logLbl.TextXAlignment = Enum.TextXAlignment.Left
logLbl.TextYAlignment = Enum.TextYAlignment.Top
logLbl.TextWrapped = true
logLbl.Parent = main
Instance.new("UICorner", logLbl).CornerRadius = UDim.new(0, 6)
local lp = Instance.new("UIPadding", logLbl)
lp.PaddingLeft = UDim.new(0, 6)
lp.PaddingTop = UDim.new(0, 5)

local function log(m)
	logLbl.Text = tostring(m)
	print("[DMP] " .. tostring(m))
end

--=========================================================
-- 9) ACTIONS
--=========================================================
local cache = { key = nil, img = nil }

local function getImage()
	local key = (urlBox.Text or "")
	if cache.img and cache.key == key then return cache.img end

	local text = key:gsub("%s", "")
	if #text < 2 then log("Paste a URL or an asset id.") return nil end

	local digits = text:match("^rbxassetid://(%d+)$")
		or text:match("^assetid://(%d+)$")
		or text:match("^(%d%d%d%d+)$")

	if digits then
		log("Loading Roblox asset " .. digits .. "...")
		local img, err = fromRobloxAsset("rbxassetid://" .. digits)
		if img then
			cache.key, cache.img = key, img
			log("Asset OK " .. img.w .. "x" .. img.h)
			return img
		end
		log("Asset failed: " .. tostring(err))
		return nil
	end

	if not text:match("^https?://") then
		log("Not a URL and not an asset id.")
		return nil
	end

	local img, err = fromURL(text, function(s) log(s) end)
	if not img then
		log("Load failed: " .. tostring(err))
		return nil
	end
	cache.key, cache.img = key, img
	log("Image OK " .. img.w .. "x" .. img.h .. (img.partial and " (partial)" or ""))
	return img
end

testBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		local okP, errP, w, h = paintTestLine()
		local cmds = {
			{
				kind = "stroke", layer = 1, erase = false,
				color = { 255, 40, 40 }, opacity = 1, size = 20,
				length = 200,
				points = { CW / 2 - 100, CH / 2, CW / 2 + 100, CH / 2 },
				widths = { 115, 115 },
			},
		}
		local packed = packCmds(cmds)
		local sent = false
		if packed then sent = sendRemote(newDrawing(cmds), packed) end
		log(("TEST local=%s remote=%s"):format(
			okP and ("ok " .. tostring(w) .. "x" .. tostring(h)) or tostring(errP),
			tostring(sent)))
	end)
end)

printBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		local img = getImage()
		if not img then return end
		local detail = math.clamp(tonumber(detailBox.Text) or 44, 8, 140)
		local d, packed, info = fit(img, detail, skipWhite)
		if not packed then log("Too big. Lower Detail.") return end
		log(("cmds=%d bytes=%d grid=%dx%d"):format(info.cmds, info.bytes, info.cols, info.rows))
	end)
end)

local busy = false
drawBtn.MouseButton1Click:Connect(function()
	if busy then return end
	busy = true
	task.spawn(function()
		local ok, err = pcall(function()
			local img = getImage()
			if not img then return end
			local detail = math.clamp(tonumber(detailBox.Text) or 44, 8, 140)

			log("Painting local canvas...")
			local okP, errP, w, h = paintImage(img)

			log("Building strokes...")
			task.wait(0.05)
			local d, packed, info = fit(img, detail, skipWhite)
			if not packed then log("Too big. Lower Detail.") return end

			local sent = sendRemote(d, packed)
			log(("local=%s remote=%s cmds=%d bytes=%d"):format(
				okP and "ok" or tostring(errP), tostring(sent), info.cmds, info.bytes))
		end)
		if not ok then log("Error: " .. tostring(err)) end
		busy = false
	end)
end)

task.spawn(function()
	local ed = scanEditable()
	local desc = "none"
	if ed then
		local okS, sz = pcall(function() return ed.Size end)
		desc = okS and (math.floor(sz.X) .. "x" .. math.floor(sz.Y)) or "found"
	end
	print("[DMP] v" .. VERSION .. " | canvas " .. CW .. "x" .. CH ..
		" | remote=" .. (draft and "yes" or "no") ..
		" | codec=" .. (codec and "yes" or "no") ..
		" | localCanvas=" .. desc)
end)
