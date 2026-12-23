--[[=========================================================
  DMP Draw Helper v7.1 (Trace + Magic Brush) | R_kurd99
  نسخة مصحّحة ومحسّنة:
   - إصلاح تتبّع الخطوط والألوان وتقليل ضغط RenderStepped
   - تحسين كشف حقول التنسيق في codec.Pack (تجنّب التقاط ID/Layer كحجم)
   - طابور إرسال آمن وتنظيف كامل عند الإغلاق (kill)
=========================================================]]

local VERSION = "7.1"
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local ContentProvider = game:GetService("ContentProvider")
local RS = game:GetService("RunService")
local RepStorage = game:GetService("ReplicatedStorage")
local LP = Players.LocalPlayer
local new = Instance.new

-- منع التشغيل المزدوج
local env = (typeof(getgenv) == "function" and getgenv()) or _G
if type(env.DMP_HELPER_KILL) == "function" then
	pcall(env.DMP_HELPER_KILL)
	env.DMP_HELPER_KILL = nil
end

-- حذف أي نسخة DMP قديمة عالقة على الشاشة
do
	local roots = {}
	if typeof(gethui) == "function" then
		local okH, h = pcall(gethui)
		if okH and h then roots[#roots + 1] = h end
	end
	local okP, pg = pcall(function() return LP:FindFirstChildOfClass("PlayerGui") end)
	if okP and pg then roots[#roots + 1] = pg end
	for _, r in ipairs(roots) do
		for _, c in ipairs(r:GetChildren()) do
			if c:IsA("ScreenGui") and string.sub(c.Name, 1, 11) == "DMP_HELPER_" then
				pcall(function() c:Destroy() end)
			end
		end
	end
end

local alive = true
local conns = {}
local written = {}
local function track(c)
	conns[#conns + 1] = c
	return c
end

local CANVAS = { w = 720, h = 516 }
local lang = "ar"
local function tr(ar, en) return lang == "ar" and ar or en end

--=========================================================
-- 1) الحالة
--=========================================================
local locked, shown = true, true
local opacity = 0.45
local SHARP = { 1, 2, 0 }
local SHARP_K = { 0.4, 0.9, 0 }
local sharpIdx = 1
local view = 1
local GRIDS = { 0, 3, 4, 6, 8 }
local gridIdx = 1
local areaIdx = 1
local AREA_AR = { "احتواء", "ملء", "تمديد" }
local AREA_EN = { "FIT", "FILL", "STRETCH" }
local SCALE = { Enum.ScaleType.Fit, Enum.ScaleType.Crop, Enum.ScaleType.Stretch }
local COLORS = { 4, 6, 8, 12 }
local colorsIdx = 2
local skipWhite = true
local GUIDES = {
	Color3.fromRGB(0, 220, 255), Color3.fromRGB(255, 0, 200), Color3.fromRGB(255, 60, 60),
	Color3.fromRGB(40, 90, 255), Color3.fromRGB(0, 0, 0), Color3.fromRGB(0, 200, 90),
}
local guideIdx = 1
local MAX_DETAIL = 480
local detail = 100
local busy, pending = false, false
local hasAsset = false
local A = {}
local curStep = 1
local cache = {
	url = nil, img = nil, body = nil, asset = nil, lastAsset = nil, assetWhy = nil, want = nil,
	bigAsset = nil, bigW = nil, bigH = nil, unverified = nil,
	edit = nil, editKey = nil, editW = nil, editH = nil, imgId = 0, srcImg = nil, srcBuf = nil
}
local MAX_FRAMES = 6000
local GRAD_COLS = 240
local GRAD_SEG = 20
local GRAD_MAX = 3200
local DEFAULT_VIEW = 1
local refreshSeq = 0

local MODES = { "edit", "grad", "blocks", "file" }
local MODE_NAME_AR = { edit = "بكسلات", grad = "تدرّج", blocks = "مربعات", file = "ملف" }
local MODE_NAME_EN = { edit = "Pixels", grad = "Gradient", blocks = "Blocks", file = "File" }
local MODE_LONG_AR = { edit = "بكسلات مباشرة", grad = "تدرّجات ناعمة", blocks = "مربعات", file = "ملف صورة" }
local MODE_LONG_EN = { edit = "direct pixels", grad = "smooth gradients", blocks = "blocks", file = "image file" }
local modeIdx = 1
local modeManual = false
local modeWhy = nil

local log, refreshLayers, refreshStep, runAnalysis, autoFit, applyOverlay, applyView
local updateBrushRef, buildGrid, gotoStep, buildPalette
local statusLbl, stepLbl, stepSwatch, brushCircle, paletteFrame, stepCountLbl, urlBox
local buildGradientLayer, ensureHi, modeInfo
local buildMagicMaps, setMagicMode
local Magic = nil
local Tpl = { got = false }
local oldPack, wrappedPack = nil, nil
local codecMod, codecTbl, draftEvent, packHooked = nil, nil, nil, false

--=========================================================
-- 2) أدوات عامة
--=========================================================
local painters = {}
local function bindText(obj, text)
	if type(text) == "function" then
		painters[#painters + 1] = function()
			if obj and obj.Parent then obj.Text = text() end
		end
		obj.Text = text()
	else
		obj.Text = text
	end
end
local function repaintAll()
	for _, p in ipairs(painters) do pcall(p) end
end
local function corner(o, r)
	local c = new("UICorner")
	c.CornerRadius = UDim.new(0, r or 6)
	c.Parent = o
	return c
end
local function stroke(o, col, th)
	local s = new("UIStroke")
	s.Color = col
	s.Thickness = th
	s.Parent = o
	return s
end
local function isPress(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end
local function spawnSafe(fn)
	task.spawn(function()
		local ok, err = xpcall(fn, function(e) return tostring(e) .. "\n" .. debug.traceback() end)
		if not ok and alive then
			warn("[DMP] ERROR: " .. tostring(err))
			if log then log("Error: " .. (tostring(err):match("^[^\n]*") or "?")) end
		end
	end)
end
local function urlEncode(s)
	return (string.gsub(tostring(s), "([^%w%-%._~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end
local function normalizeUrl(u)
	u = tostring(u or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("&amp;", "&")
	local direct = u:match("[?&]imgurl=([^&]+)")
	if direct then
		direct = direct:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
		u = direct
	end
	return u
end
local function httpBody(url)
	local headers = {
		["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
		["Accept"] = "image/png,image/*;q=0.8,*/*;q=0.5",
	}
	local fn = (syn and syn.request) or (http and http.request) or http_request or request
	if fn then
		local ok, res = pcall(fn, { Url = url, Method = "GET", Headers = headers })
		if ok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then
			return res.Body
		end
	end
	local ok2, b = pcall(function() return game:HttpGetAsync(url) end)
	if ok2 and type(b) == "string" and #b > 0 then return b end
	return nil
end

--=========================================================
-- 3) PNG decoder
--=========================================================
local DEC = (function()
	local LBASE  = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
	local LEXTRA = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
	local DBASE  = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
	local DEXTRA = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
	local CL_ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
	local OUT_CAP = 2000000

	local function inflate(data)
		local dataLen = #data
		local pos = 1
		if dataLen >= 2 then
			local cmf, flg = string.byte(data, 1), string.byte(data, 2)
			if cmf % 16 == 8 and (cmf * 256 + flg) % 31 == 0 then
				pos = 3
				if math.floor(flg / 32) % 2 == 1 then pos = 7 end
			end
		end
		local bitbuf, bitcnt, eof = 0, 0, false
		local function bits(k)
			local v, mul = 0, 1
			for _ = 1, k do
				if bitcnt == 0 then
					if pos > dataLen then eof = true; return v end
					bitbuf = string.byte(data, pos)
					pos = pos + 1
					bitcnt = 8
				end
				local b = bitbuf % 2
				v = v + b * mul
				mul = mul * 2
				bitbuf = (bitbuf - b) / 2
				bitcnt = bitcnt - 1
			end
			return v
		end
		local out, op = {}, 0
		local function put(byte)
			op = op + 1
			if op > OUT_CAP then eof = true; return end
			out[op] = byte
			if op % 40000 == 0 and task then task.wait() end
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
				if c > 0 and code - first < c then return syms[index + code - first + 1] end
				index = index + c
				first = (first + c) * 2
			end
			return nil
		end
		local litLen, distLen = {}, {}
		for i = 1, 144 do litLen[i] = 8 end
		for i = 145, 256 do litLen[i] = 9 end
		for i = 257, 280 do litLen[i] = 7 end
		for i = 281, 288 do litLen[i] = 8 end
		for i = 1, 32 do distLen[i] = 5 end
		local fLitC, fLitS = buildTree(litLen, 288)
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
				local ln = string.byte(data, pos) + string.byte(data, pos + 1) * 256
				pos = pos + 4
				local avail = dataLen - pos + 1
				if avail < ln then ln = avail; eof = true end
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
					local cl = {}
					for i = 1, 19 do cl[i] = 0 end
					for i = 1, hclen do cl[CL_ORDER[i] + 1] = bits(3) end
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
					if s < 256 then put(s)
					elseif s == 256 then break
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
		return table.concat(parts), op, eof
	end

	local function pngLooksOk(bytes)
		if type(bytes) ~= "string" or #bytes < 40 then return false end
		if string.sub(bytes, 1, 8) ~= "\137PNG\r\n\26\n" then return false end
		return string.find(bytes, "IDAT", 9, true) ~= nil and string.find(bytes, "IEND", 9, true) ~= nil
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
		local raw, _, inflateEof = inflate(table.concat(idat))
		local stride = W * ch
		if #raw < (stride + 1) then return nil, "no image data" end
		local partial = #raw < (stride + 1) * H
		local prev = {}
		for i = 1, stride do prev[i] = 0 end
		local rows, p, gotRows = {}, 1, 0
		for y = 0, H - 1 do
			if p > #raw then break end
			local f = string.byte(raw, p) or 0
			p = p + 1
			local row, complete = {}, true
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
			if y % 64 == 0 and task then task.wait() end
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
		return { w = W, h = realH, get = sample, partial = partial or inflateEof == true }
	end
	return { pngLooksOk = pngLooksOk, decodePNG = decodePNG }
end)()
local pngLooksOk, decodePNG = DEC.pngLooksOk, DEC.decodePNG

--=========================================================
-- 4) تحميل الصورة
--=========================================================
local function fetchPNG(url, w, h, forDisplay)
	local e = urlEncode(url)
	local base = "?url=%s&output=png&w=%d&h=%d&fit=inside"
	local list
	if forDisplay then
		local q = base:format(e, w, h)
		local sh = SHARP[sharpIdx]
		local extra = (sh > 0) and ("&sharp=" .. sh) or ""
		list = { "https://wsrv.nl/" .. q .. extra, "https://images.weserv.nl/" .. q .. extra, "https://wsrv.nl/" .. q }
	else
		local q = base:format(e, w, h) .. "&we"
		list = { "https://wsrv.nl/" .. q, "https://images.weserv.nl/" .. q }
	end
	for _, u in ipairs(list) do
		task.wait(0.05)
		local body = httpBody(u)
		if body and pngLooksOk(body) then return body end
	end
	if forDisplay then
		task.wait(0.05)
		local raw = httpBody(url)
		if raw and #raw <= 3500000 and pngLooksOk(raw) then return raw end
	end
	return nil
end

local function loadAnalysis(url, want)
	local sizes, seen = {}, {}
	for _, s in ipairs({ want, 200, 128, 72 }) do
		if s <= want and not seen[s] then
			seen[s] = true
			sizes[#sizes + 1] = s
		end
	end
	local lastErr = "no source answered"
	local partialImg, partialBody
	for _, s in ipairs(sizes) do
		log(tr("جارٍ التحميل... (", "Loading... (") .. s .. "px)")
		local body = fetchPNG(url, s, s)
		if body then
			log(tr("جارٍ فك الصورة (" .. s .. "px)...", "Decoding (" .. s .. "px)..."))
			local okD, img, derr = pcall(decodePNG, body)
			if okD and img then
				if not img.partial then return img, body end
				partialImg, partialBody = img, body
				lastErr = "partial decode"
			else
				lastErr = "decode: " .. tostring(okD and derr or img)
			end
		else
			lastErr = "no response"
		end
	end
	if partialImg then return partialImg, partialBody end
	return nil, lastErr
end

local gca = getcustomasset or getsynasset
local fileCounter = 0
local function writeAsset(body)
	if not (writefile and gca) then return nil end
	fileCounter = fileCounter + 1
	local name = ("dmp_helper_%d_%d.png"):format(os.time(), fileCounter)
	if not pcall(writefile, name, body) then return nil end
	written[#written + 1] = name
	local ok, asset = pcall(gca, name)
	if ok and type(asset) == "string" and asset ~= "" then return asset end
	return nil
end

--=========================================================
-- 5) الواجهة
--=========================================================
local gui = new("ScreenGui")
gui.Name = "DMP_HELPER_" .. VERSION
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 10000
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
do
	local parented = false
	if typeof(gethui) == "function" then
		parented = pcall(function() gui.Parent = gethui() end)
	end
	if not parented then gui.Parent = LP:WaitForChild("PlayerGui") end
end

local function kill()
	if not alive then return end
	alive = false
	if Magic then Magic.on = 0; Magic.down = false; Magic.queue = {} end
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	conns = {}
	if cache.edit then pcall(function() cache.edit:Destroy() end) end
	cache.edit = nil
	pcall(function() gui:Destroy() end)
	if delfile then
		for _, n in ipairs(written) do pcall(delfile, n) end
	end
	if codecMod and codecTbl and oldPack then
		if codecTbl.Pack == wrappedPack then
			pcall(function() codecTbl.Pack = oldPack end)
		elseif typeof(hookfunction) == "function" and wrappedPack then
			pcall(function() hookfunction(wrappedPack, oldPack) end)
		end
	end
	if env.DMP_HELPER_KILL == kill then env.DMP_HELPER_KILL = nil end
	print("[DMP] Draw Helper closed")
end
env.DMP_HELPER_KILL = kill

local cam = workspace.CurrentCamera
local vp0 = cam and cam.ViewportSize or Vector2.new(1280, 720)
local ovW = math.floor(math.clamp(vp0.X * 0.42, 220, 560))
local ovX, ovY = math.floor(vp0.X * 0.30), math.floor(vp0.Y * 0.14)

local overlay = new("Frame")
overlay.Name = "Overlay"
overlay.BackgroundTransparency = 1
overlay.BorderSizePixel = 0
overlay.Active = false
overlay.ZIndex = 1
overlay.Parent = gui
local ovStroke = stroke(overlay, Color3.fromRGB(255, 200, 60), 2)
ovStroke.Enabled = false

local imgLabel = new("ImageLabel")
imgLabel.BackgroundTransparency = 1
imgLabel.Size = UDim2.fromScale(1, 1)
imgLabel.ScaleType = Enum.ScaleType.Fit
imgLabel.Image = ""
imgLabel.ImageTransparency = 1
imgLabel.Visible = false
imgLabel.ZIndex = 1
imgLabel.Parent = overlay

local function mkHost(z)
	local h = new("CanvasGroup")
	h.BackgroundTransparency = 1
	h.BorderSizePixel = 0
	h.ZIndex = z
	h.Size = UDim2.fromScale(1, 1)
	h.Visible = false
	h.Parent = overlay
	return h
end
local maskHost = mkHost(2)
local edgeHost = mkHost(3)

local gridHost = new("Frame")
gridHost.BackgroundTransparency = 1
gridHost.BorderSizePixel = 0
gridHost.Size = UDim2.fromScale(1, 1)
gridHost.ZIndex = 4
gridHost.Visible = false
gridHost.Parent = overlay

local handle = new("TextButton")
handle.Size = UDim2.fromOffset(34, 34)
handle.AnchorPoint = Vector2.new(1, 1)
handle.Position = UDim2.new(1, 0, 1, 0)
handle.BackgroundColor3 = Color3.fromRGB(255, 200, 60)
handle.BorderSizePixel = 0
handle.Text = "⤡"
handle.TextColor3 = Color3.new(0, 0, 0)
handle.Font = Enum.Font.GothamBold
handle.TextSize = 18
handle.ZIndex = 10
handle.Visible = false
handle.Parent = overlay
corner(handle, 8)

--=========================================================
-- 6) سحب موحّد
--=========================================================
local function probeImage(asset, timeout)
	if type(asset) ~= "string" or asset == "" then return false end
	local prevImg, prevVis, prevTr = imgLabel.Image, imgLabel.Visible, imgLabel.ImageTransparency
	local prevOv = overlay.Visible
	overlay.Visible = true
	imgLabel.ImageTransparency = 0.98
	imgLabel.Visible = true
	imgLabel.Image = asset
	local status = nil
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ imgLabel }, function(_, st) status = st end)
		end)
	end)
	local ok = false
	local t0 = os.clock()
	while alive and os.clock() - t0 < (timeout or 4) do
		local okL, loaded = pcall(function() return imgLabel.IsLoaded end)
		if (okL and loaded == true) or status == Enum.AssetFetchStatus.Success then ok = true; break end
		if status == Enum.AssetFetchStatus.Failure or status == Enum.AssetFetchStatus.TimedOut then break end
		task.wait(0.1)
	end
	overlay.Visible = prevOv
	imgLabel.Visible = prevVis
	imgLabel.ImageTransparency = prevTr
	if not ok then imgLabel.Image = prevImg end
	return ok
end

local drag = nil
local function beginDrag(input, onMove)
	drag = { input = input, start = input.Position, onMove = onMove }
end
track(UIS.InputChanged:Connect(function(i)
	if not drag then return end
	local di = drag.input
	local ok = (di.UserInputType == Enum.UserInputType.Touch and i == di)
		or (di.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement)
	if ok then drag.onMove(Vector2.new(i.Position.X - drag.start.X, i.Position.Y - drag.start.Y)) end
end))
track(UIS.InputEnded:Connect(function(i)
	if drag then
		local di = drag.input
		if i == di or (di.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseButton1) then
			drag = nil
		end
	end
end))
overlay.InputBegan:Connect(function(i)
	if locked or drag or not isPress(i) then return end
	local x0, y0 = ovX, ovY
	beginDrag(i, function(d) ovX, ovY = x0 + d.X, y0 + d.Y; applyOverlay() end)
end)
handle.InputBegan:Connect(function(i)
	if not isPress(i) then return end
	local w0 = ovW
	local ratio = CANVAS.w / CANVAS.h
	beginDrag(i, function(d)
		local c = workspace.CurrentCamera
		local maxW = c and c.ViewportSize.X or 1600
		ovW = math.floor(math.clamp(w0 + math.max(d.X, d.Y * ratio), 80, maxW))
		applyOverlay()
	end)
end)

--=========================================================
-- 7) طبقات العرض
--=========================================================
local layerTok = {}
local function clearLayer(layer)
	layerTok[layer] = (layerTok[layer] or 0) + 1
	for _, c in ipairs(layer:GetChildren()) do c:Destroy() end
end

local function buildRects(layer, cols, rows, runsOf, colorOf, dry)
	local tok
	if not dry then clearLayer(layer); tok = layerTok[layer] end
	local count, trunc = 0, false
	local open = {}
	local function flush(o)
		count = count + 1
		if dry then return end
		local f = new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = o.c
		f.Position = UDim2.new(o.x1 / cols, 0, o.y0 / rows, 0)
		f.Size = UDim2.new((o.x2 - o.x1 + 1) / cols, 1, o.h / rows, 1)
		f.Parent = layer
	end
	for gy = 0, rows do
		local nextOpen = {}
		if gy < rows then
			local runs = runsOf(gy)
			for i = 1, #runs do
				local r = runs[i]
				local k = r[3] .. ":" .. r[1] .. ":" .. r[2]
				local o = open[k]
				if o then o.h = o.h + 1; open[k] = nil; nextOpen[k] = o
				else nextOpen[k] = { x1 = r[1], x2 = r[2], y0 = gy, h = 1, c = (not dry) and colorOf(r[3]) or nil } end
			end
		end
		for _, o in pairs(open) do flush(o) end
		open = nextOpen
		if count > MAX_FRAMES then trunc = true; break end
		if not dry and gy % 12 == 0 then
			task.wait()
			if layerTok[layer] ~= tok then return count, trunc end
		end
	end
	return count, trunc
end

local function buildLabelLayer(layer, which)
	if not A.label then clearLayer(layer); return end
	local cols, rows = A.cols, A.rows
	local function runsOf(gy)
		local out, line, gx = {}, A.label[gy], 0
		while gx < cols do
			local l = line[gx]
			if l ~= 0 and (which == nil or l == which) then
				local first = gx
				while gx + 1 < cols and line[gx + 1] == l do gx = gx + 1 end
				out[#out + 1] = { first, gx, l }
			end
			gx = gx + 1
		end
		return out
	end
	local _, trunc = buildRects(layer, cols, rows, runsOf, function(l)
		local p = A.pal[l]; return Color3.fromRGB(p[1], p[2], p[3])
	end, false)
	if trunc then log(tr("تنبيه: الأشكال كثيرة جداً فقُصّ جزء منها.", "Warning: too many shapes, part was cut.")) end
end

local function buildEdgeLayer(layer)
	if not A.edge then clearLayer(layer); return end
	local cols, rows = A.cols, A.rows
	local col = GUIDES[guideIdx]
	local function runsOf(gy)
		local out, line, gx = {}, A.edge[gy], 0
		while gx < cols do
			if line[gx] then
				local first = gx
				while gx + 1 < cols and line[gx + 1] do gx = gx + 1 end
				out[#out + 1] = { first, gx, "e" }
			end
			gx = gx + 1
		end
		return out
	end
	local _, trunc = buildRects(layer, cols, rows, runsOf, function() return col end, false)
	if trunc then log(tr("تنبيه: الحدود كثيرة جداً فقُصّ جزء منها.", "Warning: too many edges, part was cut.")) end
end

local function coarsen(f)
	local base = A.hi or A
	if f == 1 then return base.cells, base.cols, base.rows end
	local src, cols, rows = base.cells, base.cols, base.rows
	local c2, r2 = math.ceil(cols / f), math.ceil(rows / f)
	local out = {}
	for gy = 0, r2 - 1 do
		local row = {}; out[gy] = row
		for gx = 0, c2 - 1 do
			local sr, sg, sb, n = 0, 0, 0, 0
			for dy = 0, f - 1 do
				local line = src[gy * f + dy]
				if line then
					for dx = 0, f - 1 do
						local c = line[gx * f + dx]
						if c then sr = sr + c[1]; sg = sg + c[2]; sb = sb + c[3]; n = n + 1 end
					end
				end
			end
			if n < 1 then n = 1 end
			row[gx] = { sr / n, sg / n, sb / n }
		end
		if gy % 20 == 0 then task.wait() end
	end
	return out, c2, r2
end

local function quantGrid(step, cells, cols, rows)
	local g, half, floor, min = {}, step / 2, math.floor, math.min
	for gy = 0, rows - 1 do
		local line, row = cells[gy], {}; g[gy] = row
		for gx = 0, cols - 1 do
			local c = line[gx]
			local r = min(255, floor(floor(c[1] / step) * step + half))
			local gg = min(255, floor(floor(c[2] / step) * step + half))
			local b = min(255, floor(floor(c[3] / step) * step + half))
			row[gx] = r * 65536 + gg * 256 + b
		end
		if gy % 20 == 0 then task.wait() end
	end
	return g
end

local function gridRuns(grid, cols)
	return function(gy)
		local out, line, gx = {}, grid[gy], 0
		while gx < cols do
			local k = line[gx]; local first = gx
			while gx + 1 < cols and line[gx + 1] == k do gx = gx + 1 end
			out[#out + 1] = { first, gx, k }; gx = gx + 1
		end
		return out
	end
end

local TRUE_PLAN = {
	{ 1, 8 }, { 1, 16 }, { 1, 24 }, { 1, 40 }, { 2, 16 }, { 2, 24 },
	{ 2, 40 }, { 3, 24 }, { 3, 40 }, { 4, 40 }, { 4, 64 }, { 6, 64 },
}

local function buildBlocksLayer(layer)
	if not A.img then clearLayer(layer); return end
	local mySeq = refreshSeq
	ensureHi()
	if mySeq ~= refreshSeq or not alive or not (A.hi or A.cells) then clearLayer(layer); return end
	local coarse, grid, gc, gr, usedStep, usedF = {}
	for _, plan in ipairs(TRUE_PLAN) do
		local f, step = plan[1], plan[2]
		local c = coarse[f]
		if not c then
			local cells, cc, rr = coarsen(f)
			c = { cells = cells, cols = cc, rows = rr }; coarse[f] = c
		end
		local g = quantGrid(step, c.cells, c.cols, c.rows)
		grid, gc, gr, usedStep, usedF = g, c.cols, c.rows, step, f
		local n = buildRects(nil, gc, gr, gridRuns(g, gc), nil, true)
		if n <= MAX_FRAMES then break end
		task.wait()
		if mySeq ~= refreshSeq or not alive then return end
	end
	if mySeq ~= refreshSeq or not alive then return end
	local floor = math.floor
	local n, trunc = buildRects(layer, gc, gr, gridRuns(grid, gc), function(k)
		return Color3.fromRGB(floor(k / 65536), floor(k / 256) % 256, k % 256)
	end, false)
	A.trueInfo = ("blocks=%d step=%d merge=%d"):format(n, usedStep, usedF)
	A.gradInfo = nil
	if trunc then log(tr("تنبيه: الصورة كبيرة جداً لعرضها بمربعات.", "Warning: image too big for blocks.")) end
end

local function buildTrueLayer(layer)
	if MODES[modeIdx] == "grad" then buildGradientLayer(layer) else buildBlocksLayer(layer) end
end

buildGrid = function()
	for _, c in ipairs(gridHost:GetChildren()) do c:Destroy() end
	local n = GRIDS[gridIdx]
	if n <= 0 then return end
	local col = GUIDES[guideIdx]
	for i = 1, n - 1 do
		local v = new("Frame")
		v.BorderSizePixel = 0; v.BackgroundColor3 = col; v.BackgroundTransparency = 0.5
		v.Position = UDim2.new(i / n, 0, 0, 0); v.Size = UDim2.new(0, 1, 1, 0); v.Parent = gridHost
	end
	local step = (CANVAS.w / n) / CANVAS.h
	local j = 1
	while j * step < 0.999 do
		local hz = new("Frame")
		hz.BorderSizePixel = 0; hz.BackgroundColor3 = col; hz.BackgroundTransparency = 0.5
		hz.Position = UDim2.new(0, 0, j * step, 0); hz.Size = UDim2.new(1, 0, 0, 1); hz.Parent = gridHost
		j = j + 1
	end
end

local function placeHosts()
	local r = A.region
	local fx, fy, fw, fh = 0, 0, 1, 1
	if r then fx, fy, fw, fh = r[1], r[2], r[3], r[4] end
	for _, h in ipairs({ maskHost, edgeHost }) do
		h.Position = UDim2.fromScale(fx, fy); h.Size = UDim2.fromScale(fw, fh)
	end
end

applyOverlay = function()
	overlay.Size = UDim2.fromOffset(ovW, math.floor(ovW * CANVAS.h / CANVAS.w + 0.5))
	overlay.Position = UDim2.fromOffset(ovX, ovY)
	overlay.Visible = shown
	if updateBrushRef then updateBrushRef() end
end

applyView = function()
	local op = opacity
	imgLabel.Visible = hasAsset and (view == 1 or view == 2)
	imgLabel.ImageTransparency = 1 - ((view == 1) and op or op * 0.35)
	maskHost.Visible = (view == 2) or (view == 1 and not hasAsset)
	maskHost.GroupTransparency = 1 - op
	edgeHost.Visible = (view == 3)
	edgeHost.GroupTransparency = 1 - op
	gridHost.Visible = GRIDS[gridIdx] > 0
	imgLabel.ScaleType = SCALE[areaIdx]
end

refreshLayers = function()
	refreshSeq = refreshSeq + 1
	placeHosts()
	if view == 2 then
		local st = A.steps and A.steps[curStep]
		if st then buildLabelLayer(maskHost, st.idx) else clearLayer(maskHost) end
	elseif view == 1 and not hasAsset then buildTrueLayer(maskHost)
	else clearLayer(maskHost) end
	if view == 3 then buildEdgeLayer(edgeHost) else clearLayer(edgeHost) end
	buildGrid()
	applyView()
end

--=========================================================
-- 8) التحليل
--=========================================================
local function region(img)
	local ca, ia = CANVAS.w / CANVAS.h, img.w / img.h
	if areaIdx == 1 then
		local fw, fh = 1, 1
		if ia > ca then fh = ca / ia else fw = ia / ca end
		return (1 - fw) / 2, (1 - fh) / 2, fw, fh, 0, 0, img.w, img.h
	elseif areaIdx == 2 then
		local sw, sh = img.w, img.h
		if ia > ca then sw = img.h * ca else sh = img.w / ca end
		return 0, 0, 1, 1, (img.w - sw) / 2, (img.h - sh) / 2, sw, sh
	end
	return 0, 0, 1, 1, 0, 0, img.w, img.h
end

local function sampleCells(img, cols, rows)
	local _, _, _, _, sx0, sy0, sw, sh = region(img)
	local maxX, maxY, ns, cells = img.w - 1, img.h - 1, 2, {}
	for gy = 0, rows - 1 do
		local line = {}; cells[gy] = line
		for gx = 0, cols - 1 do
			local sr, sg, sb, cnt = 0, 0, 0, 0
			for jy = 1, ns do
				local py = math.clamp(math.floor(sy0 + (gy + (jy - 0.5) / ns) * sh / rows), 0, maxY)
				for jx = 1, ns do
					local px = math.clamp(math.floor(sx0 + (gx + (jx - 0.5) / ns) * sw / cols), 0, maxX)
					local rr, g, b, a = img.get(px, py)
					a = a or 255
					local w = 255 - a
					sr = sr + (rr * a + 255 * w) / 255
					sg = sg + (g * a + 255 * w) / 255
					sb = sb + (b * a + 255 * w) / 255
					cnt = cnt + 1
				end
			end
			line[gx] = { sr / cnt, sg / cnt, sb / cnt }
		end
		if gy % 10 == 0 then task.wait() end
	end
	return cells
end

ensureHi = function()
	local img = A.img
	if not img then return end
	local _, _, _, _, _, _, sw, sh = region(img)
	local hc = math.max(20, math.min(240, math.floor(sw)))
	local key = areaIdx .. ":" .. hc
	if A.hi and A.hiKey == key and A.hiImg == img then return end
	local hr = math.max(2, math.floor(hc * sh / sw + 0.5))
	A.hi = { cells = sampleCells(img, hc, hr), cols = hc, rows = hr }
	A.hiKey, A.hiImg = key, img
end

buildGradientLayer = function(layer)
	local img = A.img
	if not img then clearLayer(layer); return end
	local mySeq = refreshSeq
	local fx, fy, fw, fh, _, _, sw, sh = region(img)
	A.region = { fx, fy, fw, fh }; placeHosts()
	local gc = math.max(20, math.min(GRAD_COLS, math.floor(sw)))
	local gr
	while true do
		gr = math.max(2, math.floor(gc * sh / sw + 0.5))
		if math.ceil(gc / GRAD_SEG) * gr <= GRAD_MAX or gc <= 40 then break end
		gc = gc - 4
	end
	local key = ("%d:%d:%d"):format(areaIdx, gc, gr)
	if not (A.grad and A.grad.key == key and A.grad.img == img) then
		A.grad = { key = key, img = img, cells = sampleCells(img, gc, gr) }
	end
	if mySeq ~= refreshSeq or not alive then return end
	local cells = A.grad.cells
	clearLayer(layer)
	local tok, seg = layerTok[layer], GRAD_SEG
	local pieces, count = math.ceil(gc / seg), 0
	for gy = 0, gr - 1 do
		local line = cells[gy]
		for p = 0, pieces - 1 do
			local x0 = p * seg
			local x1 = math.min(gc - 1, x0 + seg - 1)
			local n = x1 - x0 + 1
			local f = new("Frame")
			f.BorderSizePixel = 0
			f.Position = UDim2.new(x0 / gc, 0, gy / gr, 0)
			f.Size = UDim2.new(n / gc, 1, 1 / gr, 1)
			if n == 1 then
				local c = line[x0]
				f.BackgroundColor3 = Color3.new(c[1] / 255, c[2] / 255, c[3] / 255)
			else
				f.BackgroundColor3 = Color3.new(1, 1, 1)
				local kps = {}
				for j = 0, n - 1 do
					local c = line[x0 + j]
					local t = (j == 0) and 0 or ((j == n - 1) and 1 or (j + 0.5) / n)
					kps[#kps + 1] = ColorSequenceKeypoint.new(t, Color3.new(c[1] / 255, c[2] / 255, c[3] / 255))
				end
				local g = new("UIGradient"); g.Color = ColorSequence.new(kps); g.Parent = f
			end
			f.Parent = layer; count = count + 1
		end
		if gy % 6 == 0 then
			task.wait()
			if layerTok[layer] ~= tok or not alive then return end
		end
	end
	A.gradInfo = ("%dx%d"):format(gc, gr)
	A.trueInfo = ("gradient %dx%d pieces=%d"):format(gc, gr, count)
end

local function medianCut(px, k)
	local boxes = { px }
	while #boxes < k do
		local bi, best, bch = nil, 0, 1
		for i, b in ipairs(boxes) do
			if #b > 1 then
				local mn, mx = { 255, 255, 255 }, { 0, 0, 0 }
				for _, p in ipairs(b) do
					for c = 1, 3 do
						local v = p[c]
						if v < mn[c] then mn[c] = v end
						if v > mx[c] then mx[c] = v end
					end
				end
				for c = 1, 3 do
					local score = (mx[c] - mn[c]) * math.sqrt(#b)
					if score > best then best, bi, bch = score, i, c end
				end
			end
		end
		if not bi then break end
		local b, ch = boxes[bi], bch
		table.sort(b, function(p, q) return p[ch] < q[ch] end)
		local mid = math.floor(#b / 2)
		local b1, b2 = {}, {}
		for i = 1, #b do
			if i <= mid then b1[#b1 + 1] = b[i] else b2[#b2 + 1] = b[i] end
		end
		boxes[bi] = b1; boxes[#boxes + 1] = b2
		task.wait()
	end
	local pal = {}
	for _, b in ipairs(boxes) do
		local sr, sg, sb = 0, 0, 0
		for _, p in ipairs(b) do sr = sr + p[1]; sg = sg + p[2]; sb = sb + p[3] end
		local n = math.max(1, #b)
		pal[#pal + 1] = { sr / n, sg / n, sb / n }
	end
	return pal
end

local function nearest(pal, r, g, b)
	local bi, bd = 1, math.huge
	for i, p in ipairs(pal) do
		local dr, dg, db = r - p[1], g - p[2], b - p[3]
		local d = dr * dr * 0.3 + dg * dg * 0.59 + db * db * 0.11
		if d < bd then bd, bi = d, i end
	end
	return bi
end
local function lumaOf(r, g, b) return 0.299 * r + 0.587 * g + 0.114 * b end

local function colorBase(r, g, b)
	local h, s, v = Color3.fromRGB(r, g, b):ToHSV(); h = h * 360
	if v < 0.14 then return "black" end
	if s < 0.13 then
		if v > 0.9 then return "white" elseif v > 0.55 then return "lgray" elseif v > 0.3 then return "gray" end
		return "dgray"
	end
	if h < 15 or h >= 345 then return "red" end
	if h < 42 then return (v < 0.62) and "brown" or "orange" end
	if h < 68 then return "yellow" end
	if h < 165 then return "green" end
	if h < 200 then return "cyan" end
	if h < 258 then return "blue" end
	if h < 295 then return "purple" end
	return "pink"
end
local NAME_AR = { black = "أسود", white = "أبيض", lgray = "رمادي فاتح", gray = "رمادي", dgray = "رمادي غامق",
	red = "أحمر", brown = "بني", orange = "برتقالي", yellow = "أصفر", green = "أخضر", cyan = "سماوي",
	blue = "أزرق", purple = "بنفسجي", pink = "وردي" }
local NAME_EN = { black = "black", white = "white", lgray = "light gray", gray = "gray", dgray = "dark gray",
	red = "red", brown = "brown", orange = "orange", yellow = "yellow", green = "green", cyan = "cyan",
	blue = "blue", purple = "purple", pink = "pink" }
local NEUTRAL = { black = true, white = true, lgray = true, gray = true, dgray = true, brown = true }

local function colorLabel(r, g, b)
	local base = colorBase(r, g, b)
	local _, s, v = Color3.fromRGB(r, g, b):ToHSV()
	local mod = nil
	if not NEUTRAL[base] then
		if v > 0.85 and s < 0.5 then mod = "light" elseif v < 0.45 then mod = "dark" end
	end
	if lang == "ar" then
		local n = NAME_AR[base]
		if mod == "light" then n = n .. " فاتح" elseif mod == "dark" then n = n .. " غامق" end
		return n
	end
	local n = NAME_EN[base]
	return mod and (mod .. " " .. n) or n
end

local function analyze()
	local img = A.img
	if not img then return false, "no image" end
	local fx, fy, fw, fh, _, _, sw, sh = region(img)
	local cols = math.clamp(math.floor(detail), 20, MAX_DETAIL)
	cols = math.min(cols, math.max(20, math.floor(sw)))
	local rows = math.max(2, math.floor(cols * sh / sw + 0.5))
	local cells = sampleCells(img, cols, rows)
	local px, thr = {}, 232
	for gy = 0, rows - 1 do
		for gx = 0, cols - 1 do
			local c = cells[gy][gx]
			if skipWhite and c[1] > thr and c[2] > thr and c[3] > thr then c.blank = true
			else px[#px + 1] = c end
		end
	end
	if #px < 6 then
		A.cols, A.rows, A.cells = cols, rows, cells
		A.region = { fx, fy, fw, fh }
		A.label, A.pal, A.steps, A.edge, A.zoneCells = nil, nil, nil, nil, nil
		return false, "nothing"
	end
	local samplePx = px
	if #px > 6000 then
		samplePx = {}
		local stp, i = #px / 6000, 1
		while i <= #px do samplePx[#samplePx + 1] = px[math.floor(i)]; i = i + stp end
	end
	local pal = medianCut(samplePx, COLORS[colorsIdx])
	local label = {}
	for gy = 0, rows - 1 do label[gy] = {} end
	local function assignAll()
		for gy = 0, rows - 1 do
			local line, lab = cells[gy], label[gy]
			for gx = 0, cols - 1 do
				local c = line[gx]
				lab[gx] = c.blank and 0 or nearest(pal, c[1], c[2], c[3])
			end
			if gy % 20 == 0 then task.wait() end
		end
	end
	local function recount()
		local sums = {}
		for i = 1, #pal do sums[i] = { 0, 0, 0, 0 } end
		for gy = 0, rows - 1 do
			for gx = 0, cols - 1 do
				local l = label[gy][gx]
				if l ~= 0 then
					local c, s = cells[gy][gx], sums[l]
					s[1] = s[1] + c[1]; s[2] = s[2] + c[2]; s[3] = s[3] + c[3]; s[4] = s[4] + 1
				end
			end
		end
		return sums
	end
	assignAll()
	for _ = 1, 2 do
		local sums = recount()
		local newPal = {}
		local minArea = math.max(3, math.floor(#px * 0.004))
		for _, s in ipairs(sums) do
			if s[4] > 0 and (s[4] >= minArea or #sums == 1) then
				newPal[#newPal + 1] = { s[1] / s[4], s[2] / s[4], s[3] / s[4] }
			end
		end
		if #newPal == 0 then newPal[1] = pal[1] end
		pal = newPal; assignAll(); task.wait()
	end
	local copy = {}
	for gy = 0, rows - 1 do
		copy[gy] = {}
		for gx = 0, cols - 1 do copy[gy][gx] = label[gy][gx] end
	end
	for gy = 1, rows - 2 do
		for gx = 1, cols - 2 do
			local l = copy[gy][gx]
			if l ~= 0 then
				local cnt = {}
				for dy = -1, 1 do
					for dx = -1, 1 do
						if not (dx == 0 and dy == 0) then
							local nl = copy[gy + dy][gx + dx]
							cnt[nl] = (cnt[nl] or 0) + 1
						end
					end
				end
				if (cnt[l] or 0) <= 1 then
					local bl, bc = l, 0
					for nl, c in pairs(cnt) do
						if nl ~= 0 and c > bc then bl, bc = nl, c end
					end
					if bc >= 4 then label[gy][gx] = bl end
				end
			end
		end
		if gy % 20 == 0 then task.wait() end
	end
	local K = #pal
	local stats = {}
	for i = 1, K do stats[i] = { idx = i, area = 0, per = 0, zone = { 0, 0, 0, 0, 0, 0, 0, 0, 0 } } end
	local zoneCells = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
	for gy = 0, rows - 1 do
		for gx = 0, cols - 1 do
			local zi = math.min(2, math.floor(gy * 3 / rows)) * 3 + math.min(2, math.floor(gx * 3 / cols)) + 1
			zoneCells[zi] = zoneCells[zi] + 1
			local l = label[gy][gx]
			if l ~= 0 then
				local s = stats[l]; s.area = s.area + 1; s.zone[zi] = s.zone[zi] + 1
				local edge = (gx > 0 and label[gy][gx - 1] ~= l) or (gx < cols - 1 and label[gy][gx + 1] ~= l)
					or (gy > 0 and label[gy - 1][gx] ~= l) or (gy < rows - 1 and label[gy + 1][gx] ~= l)
				if edge then s.per = s.per + 1 end
			end
		end
	end
	local cellPx, total = CANVAS.w * fw / cols, cols * rows
	local others, outlines = {}, {}
	for i, s in ipairs(stats) do
		local p = pal[i]
		s.r, s.g, s.b = math.floor(p[1] + 0.5), math.floor(p[2] + 0.5), math.floor(p[3] + 0.5)
		s.hex = string.format("#%02X%02X%02X", s.r, s.g, s.b)
		s.luma = lumaOf(s.r, s.g, s.b)
		s.share = s.area / total; s.cover = s.share * fw * fh
		s.edgeRatio = s.per / math.max(1, s.area)
		s.thick = 2 * s.area / math.max(1, s.per)
		s.recPx = math.clamp(s.thick * cellPx * 1.05, 2, 160)
		if s.area > 0 then
			if s.luma < 85 and s.edgeRatio > 0.55 then outlines[#outlines + 1] = s
			else others[#others + 1] = s end
		end
	end
	table.sort(others, function(a, b) return a.area > b.area end)
	table.sort(outlines, function(a, b) return a.area > b.area end)
	local steps = {}
	for _, s in ipairs(others) do steps[#steps + 1] = s end
	for _, s in ipairs(outlines) do steps[#steps + 1] = s end
	for n, s in ipairs(steps) do
		if s.luma < 85 and s.edgeRatio > 0.55 then s.kind = "outline"
		elseif n == 1 and s.share >= 0.28 then s.kind = "base"
		elseif s.share < 0.03 then s.kind = "detail"
		else s.kind = "shape" end
	end
	local baseSt = steps[1]
	if baseSt and baseSt.kind == "base" then
		for n = 2, #steps do
			local s = steps[n]
			if s.kind == "shape" then
				local dr, dg, db = s.r - baseSt.r, s.g - baseSt.g, s.b - baseSt.b
				if math.sqrt(dr * dr + dg * dg + db * db) < 70 and s.share < 0.15 then s.kind = "shade" end
			end
		end
	end
	local function lum(gy, gx)
		local c = cells[gy][gx]
		return c.blank and 255 or lumaOf(c[1], c[2], c[3])
	end
	local edge = {}
	for gy = 0, rows - 1 do
		local e = {}; edge[gy] = e
		for gx = 0, cols - 1 do
			local l0 = lum(gy, gx)
			local dx = (gx + 1 < cols) and math.abs(l0 - lum(gy, gx + 1)) or 0
			local dy = (gy + 1 < rows) and math.abs(l0 - lum(gy + 1, gx)) or 0
			e[gx] = (dx + dy) > 40
		end
		if gy % 20 == 0 then task.wait() end
	end
	A.cols, A.rows, A.cells, A.label, A.pal = cols, rows, cells, label, pal
	A.region = { fx, fy, fw, fh }
	A.steps, A.edge, A.zoneCells = steps, edge, zoneCells
	return true
end

--=========================================================
-- 9) نصوص الخطوات والواجهة المساعدة
--=========================================================
local KIND_AR = { base = "الأساس / الخلفية", shape = "شكل رئيسي", shade = "ظلال وإضاءة", detail = "تفاصيل", outline = "خطوط وحدود" }
local KIND_EN = { base = "Base / background", shape = "Main shape", shade = "Shading / light", detail = "Details", outline = "Outline & lines" }
local TIP_AR = {
	base = "غطِّ هذه المساحة الكبيرة أولاً بفرشاة كبيرة أو أداة التعبئة إن وُجدت.",
	shape = "املأ الأشكال بهذا اللون وتتبّع الظل المعروض.",
	shade = "ظلال/إضاءة: ضغط خفيف أو شفافية أقل.",
	detail = "تفاصيل صغيرة: حركات قصيرة وبطيئة.",
	outline = "الآن الخطوط والحدود: قلم رفيع وحركة ثابتة.",
}
local TIP_EN = {
	base = "Cover this big area first with a large brush or fill tool.",
	shape = "Fill the shapes with this color, following the shadow.",
	shade = "Shading/light: lighter pressure or lower opacity.",
	detail = "Small details: short slow strokes.",
	outline = "Now the lines and borders: thin pen, steady hand.",
}
local BRUSH_AR = { "رفيع جداً", "رفيع", "متوسط", "سميك", "سميك جداً" }
local BRUSH_EN = { "very thin", "thin", "medium", "thick", "very thick" }
local ZONE_AR = { "أعلى اليسار", "أعلى الوسط", "أعلى اليمين", "يسار", "الوسط", "يمين", "أسفل اليسار", "أسفل الوسط", "أسفل اليمين" }
local ZONE_EN = { "top-left", "top", "top-right", "left", "center", "right", "bottom-left", "bottom", "bottom-right" }

local function brushClass(px)
	if px < 6 then return 1 elseif px < 14 then return 2 elseif px < 30 then return 3 elseif px < 60 then return 4 end
	return 5
end
local function zoneText(st)
	local names, list = (lang == "ar") and ZONE_AR or ZONE_EN, {}
	for z = 1, 9 do list[#list + 1] = { z = z, cov = st.zone[z] / math.max(1, A.zoneCells[z]) } end
	table.sort(list, function(a, b) return a.cov > b.cov end)
	local strong = 0
	for _, e in ipairs(list) do if e.cov >= 0.2 then strong = strong + 1 end end
	if strong >= 8 then return tr("كل اللوحة تقريباً", "almost the whole canvas") end
	local out = {}
	for _, e in ipairs(list) do if e.cov >= 0.2 and #out < 4 then out[#out + 1] = names[e.z] end end
	local sep = tr("، ", ", ")
	if #out == 0 then
		for _, e in ipairs(list) do if e.cov > 0.04 and #out < 3 then out[#out + 1] = names[e.z] end end
		return #out == 0 and tr("متفرق", "scattered") or (tr("متفرق: ", "scattered: ") .. table.concat(out, sep))
	end
	return table.concat(out, sep)
end
local function stepText(i)
	local st = A.steps and A.steps[i]
	if not st then return tr("حمّل صورة أولاً.", "Load an image first.") end
	local cls, ar = brushClass(st.recPx), (lang == "ar")
	local L = {
		string.format("<b>%s %d / %d — %s</b>", tr("الخطوة", "Step"), i, #A.steps, ar and KIND_AR[st.kind] or KIND_EN[st.kind]),
		string.format("%s <b>%s</b>  %s", tr("اللون:", "Color:"), colorLabel(st.r, st.g, st.b), st.hex),
		string.format("RGB: %d, %d, %d", st.r, st.g, st.b),
		string.format("%s <b>%s</b> (~%d px)", tr("القلم:", "Pen:"), ar and BRUSH_AR[cls] or BRUSH_EN[cls], math.floor(st.recPx + 0.5)),
		string.format("%s %s", tr("المكان:", "Where:"), zoneText(st)),
		string.format("<i>%s</i>", ar and TIP_AR[st.kind] or TIP_EN[st.kind]),
	}
	return table.concat(L, "\n")
end
updateBrushRef = function()
	if not brushCircle then return end
	local st = A.steps and A.steps[curStep]
	if not st then brushCircle.Visible = false; return end
	local d = math.clamp(st.recPx * ovW / CANVAS.w, 3, 80)
	brushCircle.Size = UDim2.fromOffset(d, d)
	brushCircle.BackgroundColor3 = Color3.fromRGB(st.r, st.g, st.b)
	brushCircle.Visible = true
end
refreshStep = function()
	if not stepLbl then return end
	stepLbl.Text = stepText(curStep)
	stepLbl.TextXAlignment = (lang == "ar") and Enum.TextXAlignment.Right or Enum.TextXAlignment.Left
	local st = A.steps and A.steps[curStep]
	if st then
		stepSwatch.BackgroundColor3 = Color3.fromRGB(st.r, st.g, st.b)
		stepSwatch.Text = st.hex
		stepSwatch.TextColor3 = (st.luma > 140) and Color3.new(0, 0, 0) or Color3.new(1, 1, 1)
		stepCountLbl.Text = curStep .. " / " .. #A.steps
	else
		stepSwatch.Text = ""; stepCountLbl.Text = "- / -"
	end
	for _, b in ipairs(paletteFrame:GetChildren()) do
		if b:IsA("TextButton") then
			local sk = b:FindFirstChildOfClass("UIStroke")
			if sk then sk.Enabled = (b.LayoutOrder == curStep) end
		end
	end
	updateBrushRef()
end
gotoStep = function(i, goView)
	if not A.steps or #A.steps == 0 then return end
	curStep = ((i - 1) % #A.steps) + 1
	if goView then view = 2 end
	refreshLayers(); refreshStep(); repaintAll()
end
buildPalette = function()
	for _, c in ipairs(paletteFrame:GetChildren()) do if c:IsA("TextButton") then c:Destroy() end end
	local n = #(A.steps or {})
	for i = 1, n do
		local st = A.steps[i]
		local b = new("TextButton")
		b.LayoutOrder = i; b.BackgroundColor3 = Color3.fromRGB(st.r, st.g, st.b); b.BorderSizePixel = 0
		b.Text = tostring(i); b.TextColor3 = (st.luma > 140) and Color3.new(0, 0, 0) or Color3.new(1, 1, 1)
		b.Font = Enum.Font.GothamBold; b.TextSize = 12; b.Parent = paletteFrame
		corner(b, 6)
		local sk = stroke(b, Color3.fromRGB(255, 200, 60), 2.5); sk.Enabled = (i == curStep)
		b.MouseButton1Click:Connect(function() gotoStep(i, true) end)
	end
	paletteFrame.Size = UDim2.new(1, -6, 0, math.max(1, math.ceil(n / 8)) * 36)
end
runAnalysis = function()
	if not A.img then log(tr("حمّل صورة أولاً.", "Load an image first.")); return end
	if busy then pending = true; return end
	busy = true
	spawnSafe(function()
		local ok, err = pcall(function()
			log(tr("جارٍ تحليل الألوان...", "Analyzing colors..."))
			local okA = analyze()
			buildMagicMaps()
			curStep = 1
			buildPalette(); refreshLayers(); refreshStep(); repaintAll()
			if not okA then
				log(tr("الصورة فاتحة جداً للخطوات.", "Image too light for steps.") .. modeInfo()); return
			end
			local viewNames = (lang == "ar") and { "صورة", "خطوة", "حدود" } or { "IMAGE", "STEP", "EDGES" }
			log(string.format(tr("جاهز: %d خطوة | %dx%d | %s", "Ready: %d steps | %dx%d | %s"),
				#A.steps, A.cols, A.rows, viewNames[view]) .. modeInfo())
		end)
		busy = false
		if not ok then error(err, 0) end
		if pending then pending = false; runAnalysis() end
	end)
end

--=========================================================
-- 10) التحميل والعرض
--=========================================================
local function wantSize() return math.clamp(math.ceil(detail), 240, 480) end
local function pngSize(data)
	local okW, w = pcall(string.unpack, ">I4", data, 17)
	local okH, h = pcall(string.unpack, ">I4", data, 21)
	return (okW and okH) and w or nil, (okW and okH) and h or nil
end
local function shortWhy(w)
	w = tostring(w or "?"):gsub("\n.*", "")
	return #w > 70 and string.sub(w, 1, 70) or w
end
local function destroyEdit()
	if cache.edit then pcall(function() cache.edit:Destroy() end) end
	cache.edit, cache.editKey, cache.editW, cache.editH = nil, nil, nil, nil
end
local function clearImgLabel()
	pcall(function() imgLabel.ImageContent = Content.none end)
	imgLabel.Image = ""
end
local function setEditable(ei)
	local ok = pcall(function() imgLabel.ImageContent = Content.fromObject(ei) end)
	return ok or pcall(function() ei.Parent = imgLabel end)
end
local function createEditable(w, h)
	local ok, ei = pcall(function() return game:GetService("AssetService"):CreateEditableImage({ Size = Vector2.new(w, h) }) end)
	if ok and ei then return true, ei end
	local ok2, e2 = pcall(function() local e = Instance.new("EditableImage"); e.Size = Vector2.new(w, h); return e end)
	return (ok2 and e2) and true or false, e2 or ei
end
local function writeEditable(ei, w, h, data)
	local ok, err = pcall(function() ei:WritePixelsBuffer(Vector2.new(0, 0), Vector2.new(w, h), data) end)
	if ok then return true end
	return false, shortWhy(err)
end
local function verifyEditable(ei, tw, th, data)
	local cx, cy = math.floor(tw / 2), math.floor(th / 2)
	local ok, rb = pcall(function() return ei:ReadPixelsBuffer(Vector2.new(cx, cy), Vector2.new(1, 1)) end)
	if not ok or typeof(rb) ~= "buffer" or buffer.len(rb) < 3 then return true end
	local off = (cy * tw + cx) * 4
	if off + 2 >= buffer.len(data) then return true end
	for c = 0, 2 do
		if math.abs(buffer.readu8(rb, c) - buffer.readu8(data, off + c)) > 3 then return false end
	end
	return true
end
local function fitSize(w, h, cap)
	local s = math.min(cap / w, cap / h)
	return math.max(1, math.floor(w * s + 0.5)), math.max(1, math.floor(h * s + 0.5))
end
local function ensureSrc(img)
	if cache.srcImg == img and cache.srcBuf then return cache.srcBuf end
	local sw, sh = img.w, img.h
	local b = buffer.create(sw * sh * 3)
	local get, floor, o = img.get, math.floor, 0
	for y = 0, sh - 1 do
		for x = 0, sw - 1 do
			local r, g, bl, a = get(x, y); a = a or 255
			if a < 255 then
				local w = 255 - a
				r = (r * a + 255 * w) / 255; g = (g * a + 255 * w) / 255; bl = (bl * a + 255 * w) / 255
			end
			buffer.writeu8(b, o, floor(r + 0.5)); buffer.writeu8(b, o + 1, floor(g + 0.5)); buffer.writeu8(b, o + 2, floor(bl + 0.5))
			o = o + 3
		end
		if y % 24 == 0 then task.wait(); if not alive then return nil end end
	end
	cache.srcImg, cache.srcBuf = img, b
	return b
end
local function renderUpscaled(img, tw, th, k)
	local src = ensureSrc(img); if not src then return nil end
	local sw, sh, floor = img.w, img.h, math.floor
	local rd, wr = buffer.readu8, buffer.writeu8
	local x0s, x1s, fxs = table.create(tw), table.create(tw), table.create(tw)
	for tx = 0, tw - 1 do
		local sx = math.clamp((tx + 0.5) * sw / tw - 0.5, 0, sw - 1)
		local x0 = floor(sx); local x1 = math.min(sw - 1, x0 + 1)
		x0s[tx + 1], x1s[tx + 1], fxs[tx + 1] = x0 * 3, x1 * 3, sx - x0
	end
	local up, stride, o = buffer.create(tw * th * 4), sw * 3, 0
	for ty = 0, th - 1 do
		local sy = math.clamp((ty + 0.5) * sh / th - 0.5, 0, sh - 1)
		local y0 = floor(sy); local y1 = math.min(sh - 1, y0 + 1)
		local fy, gy = sy - y0, 1 - (sy - y0)
		local rowA, rowB = y0 * stride, y1 * stride
		for i = 1, tw do
			local xa, xb, fx = x0s[i], x1s[i], fxs[i]; local gx = 1 - fx
			local w00, w10, w01, w11 = gx * gy, fx * gy, gx * fy, fx * fy
			local a0, a1, b0, b1 = rowA + xa, rowA + xb, rowB + xa, rowB + xb
			wr(up, o, floor(rd(src, a0) * w00 + rd(src, a1) * w10 + rd(src, b0) * w01 + rd(src, b1) * w11 + 0.5))
			wr(up, o + 1, floor(rd(src, a0 + 1) * w00 + rd(src, a1 + 1) * w10 + rd(src, b0 + 1) * w01 + rd(src, b1 + 1) * w11 + 0.5))
			wr(up, o + 2, floor(rd(src, a0 + 2) * w00 + rd(src, a1 + 2) * w10 + rd(src, b0 + 2) * w01 + rd(src, b1 + 2) * w11 + 0.5))
			wr(up, o + 3, 255); o = o + 4
		end
		if ty % 6 == 0 then task.wait(); if not alive then return nil end end
	end
	if k <= 0 then return up end
	local out, d, rowBytes = buffer.create(tw * th * 4), math.max(1, floor(tw / sw / 2 + 0.5)), tw * 4
	for ty = 0, th - 1 do
		local yu, yd = math.max(0, ty - d), math.min(th - 1, ty + d)
		local base, bu, bd = ty * rowBytes, yu * rowBytes, yd * rowBytes
		for tx = 0, tw - 1 do
			local xl, xr = math.max(0, tx - d), math.min(tw - 1, tx + d)
			local p, pu, pd, pl, pr = base + tx * 4, bu + tx * 4, bd + tx * 4, base + xl * 4, base + xr * 4
			for c = 0, 2 do
				local v = rd(up, p + c)
				local n = math.clamp(v + k * (4 * v - rd(up, pu + c) - rd(up, pd + c) - rd(up, pl + c) - rd(up, pr + c)), 0, 255)
				wr(out, p + c, floor(n + 0.5))
			end
			wr(out, p + 3, 255)
		end
		if ty % 6 == 0 then task.wait(); if not alive then return nil end end
	end
	return out
end
local function buildEditable()
	local img = cache.img; if not img then return false, "no image" end
	local key = tostring(cache.imgId) .. ":" .. tostring(sharpIdx)
	if cache.edit and cache.editKey == key then return true end
	destroyEdit()
	if not (type(buffer) == "table" and buffer.create) then return false, "no buffer library" end
	local k, lastWhy = SHARP_K[sharpIdx], "?"
	for _, cap in ipairs({ 1024, 512 }) do
		local tw, th = fitSize(img.w, img.h, cap)
		local data = renderUpscaled(img, tw, th, k)
		if not data then return false, "cancelled" end
		local okE, ei = createEditable(tw, th)
		if not okE then return false, "EditableImage: " .. tostring(ei) end
		local okW, errW = writeEditable(ei, tw, th, data)
		if okW and verifyEditable(ei, tw, th, data) then
			cache.edit, cache.editKey, cache.editW, cache.editH = ei, key, tw, th; return true
		end
		pcall(function() ei:Destroy() end)
		lastWhy = okW and "readback mismatch" or ("write: " .. tostring(errW))
	end
	return false, lastWhy
end
local function prepareDisplayAsset(url, body)
	if not (writefile and gca) then cache.assetWhy = "no writefile/getcustomasset"; return end
	cache.bigAsset = nil
	for i, item in ipairs({ { 1024, 7 }, { 512, 5 } }) do
		local s, limit = item[1], item[2]
		local data = fetchPNG(url, s, s, true)
		if not data and i == 2 then data = body end
		if data then
			local asset = writeAsset(data)
			if asset then
				cache.lastAsset = asset
				if not cache.bigAsset then cache.bigAsset = asset; cache.bigW, cache.bigH = pngSize(data) end
				cache.assetW, cache.assetH = pngSize(data)
				if probeImage(asset, limit) then
					cache.asset, cache.assetWhy, cache.unverified = asset, nil, nil; return
				end
			end
		end
	end
	if cache.bigAsset then
		cache.asset, cache.assetW, cache.assetH, cache.unverified, cache.assetWhy = cache.bigAsset, cache.bigW, cache.bigH, true, nil
	end
end
local function applyMode(idx)
	local m = MODES[idx]
	if m == "edit" then
		local ok, why = buildEditable(); if not ok then return false, why end
		clearImgLabel()
		if not setEditable(cache.edit) then return false, "assign failed" end
		hasAsset = true
	elseif m == "file" then
		if not cache.asset then prepareDisplayAsset(cache.url, cache.body) end
		if not cache.asset then return false, shortWhy(cache.assetWhy) end
		clearImgLabel(); imgLabel.Image = cache.asset; hasAsset = true
	else
		clearImgLabel(); hasAsset = false
	end
	modeIdx = idx; return true
end
local function chooseDisplay(forceIdx)
	modeWhy = nil
	local idx = forceIdx or (modeManual and modeIdx or 1)
	local ok, why = applyMode(idx)
	if not ok then
		modeWhy = (lang == "ar" and MODE_NAME_AR or MODE_NAME_EN)[MODES[idx]] .. ": " .. shortWhy(why)
		applyMode(2)
	end
end
modeInfo = function()
	local m, ar = MODES[modeIdx], (lang == "ar")
	local s = (ar and " | النوع: " or " | Mode: ") .. (ar and MODE_LONG_AR[m] or MODE_LONG_EN[m])
	if m == "edit" and cache.editW then s = s .. " " .. cache.editW .. "x" .. cache.editH end
	if m == "grad" and A.gradInfo then s = s .. " " .. A.gradInfo end
	if m == "file" then s = s .. " " .. tostring(cache.assetW or "?") .. "x" .. tostring(cache.assetH or "?") end
	if modeWhy then s = s .. " | " .. modeWhy end
	return s
end
local function switchTo(idx)
	if busy then log(tr("انتظر...", "Wait...")); return end
	modeManual = true
	if not cache.img then modeIdx = idx; repaintAll(); return end
	busy = true
	spawnSafe(function()
		local ok, err = pcall(function()
			chooseDisplay(idx); applyView(); refreshLayers(); repaintAll()
		end)
		busy = false; if not ok then error(err, 0) end
	end)
end
local function reapplyDisplay()
	if busy or not cache.img then return end
	busy = true
	spawnSafe(function()
		local ok, err = pcall(function() chooseDisplay(nil); applyView(); refreshLayers(); repaintAll() end)
		busy = false; if not ok then error(err, 0) end
	end)
end
local function doLoad()
	if busy then log(tr("ما زال يعمل...", "Still working...")); return end
	local url = normalizeUrl(urlBox.Text)
	if not url:match("^https?://") then log(tr("الرابط غير صحيح.", "Invalid URL.")); return end
	busy = true
	spawnSafe(function()
		local success = false
		local ok, err = pcall(function()
			local want = wantSize()
			local img, body = cache.img, cache.body
			if not (cache.url == url and img and (cache.want or 0) >= want) then
				img, body = loadAnalysis(url, want)
				if not img then log(tr("فشل التحميل: ", "Load failed: ") .. tostring(body)); return end
				if cache.url ~= url then destroyEdit(); cache.asset, cache.lastAsset, cache.bigAsset = nil, nil, nil end
				cache.imgId = cache.imgId + 1; cache.srcImg, cache.srcBuf = nil, nil
				cache.url, cache.img, cache.body, cache.want = url, img, body, want
			end
			A.img = img; view = DEFAULT_VIEW; chooseDisplay(nil)
			if not hasAsset then clearLayer(maskHost) end
			applyView(); repaintAll(); success = true
		end)
		busy = false; if not ok then error(err, 0) end
		if success then runAnalysis() end
	end)
end
autoFit = function()
	local pg = LP:FindFirstChildOfClass("PlayerGui"); if not pg then return end
	local target, vpx = 720 / 516, (workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize.X or 1280)
	local best, bestArea
	for _, d in ipairs(pg:GetDescendants()) do
		if d:IsA("GuiObject") and d.Visible and not d:IsDescendantOf(gui) then
			local s = d.AbsoluteSize
			if s.X >= 200 and s.Y >= 140 and s.X < vpx * 0.97 and math.abs(s.X / s.Y - target) / target < 0.05 then
				local area = s.X * s.Y
				if not bestArea or area > bestArea then best, bestArea = d, area end
			end
		end
	end
	if not best then log(tr("لم أجد اللوحة تلقائياً.", "Canvas not found.")); return end
	local pos, size = best.AbsolutePosition, best.AbsoluteSize
	ovX, ovY, ovW = pos.X, pos.Y, size.X
	CANVAS.h = CANVAS.w * size.Y / size.X
	applyOverlay()
	log(tr("تم الضبط على: ", "Aligned to: ") .. best.Name)
	if A.img then runAnalysis() end
end

--=========================================================
-- 11) لوحة التحكم
--=========================================================
local fullH = math.floor(math.clamp(vp0.Y - 60, 220, 480))
local main = new("Frame")
main.Name = "Panel"; main.Size = UDim2.fromOffset(316, fullH); main.Position = UDim2.fromOffset(10, 36)
main.BackgroundColor3 = Color3.fromRGB(22, 22, 26); main.BorderSizePixel = 0; main.Active = true; main.ZIndex = 20; main.Parent = gui
corner(main, 10); stroke(main, Color3.fromRGB(70, 70, 82), 1)
local header = new("Frame"); header.Size = UDim2.new(1, 0, 0, 30); header.BackgroundColor3 = Color3.fromRGB(32, 32, 40); header.BorderSizePixel = 0; header.Parent = main; corner(header, 10)
local titleLbl = new("TextLabel"); titleLbl.Size = UDim2.new(1, -130, 1, 0); titleLbl.Position = UDim2.new(0, 8, 0, 0); titleLbl.BackgroundTransparency = 1
titleLbl.Text = "DMP Magic v" .. VERSION; titleLbl.TextColor3 = Color3.fromRGB(235, 235, 245); titleLbl.Font = Enum.Font.GothamBold; titleLbl.TextSize = 13; titleLbl.TextXAlignment = Enum.TextXAlignment.Left; titleLbl.Parent = header
header.InputBegan:Connect(function(i)
	if not isPress(i) then return end
	local p0 = main.AbsolutePosition
	beginDrag(i, function(d) main.Position = UDim2.fromOffset(p0.X + d.X, p0.Y + d.Y) end)
end)
local function hdrBtn(xOff, col, text)
	local b = new("TextButton"); b.Size = UDim2.fromOffset(26, 22); b.Position = UDim2.new(1, xOff, 0, 4); b.BackgroundColor3 = col; b.BorderSizePixel = 0; b.TextColor3 = Color3.new(1, 1, 1); b.Font = Enum.Font.GothamBold; b.TextSize = 13; b.Parent = header; corner(b, 5); bindText(b, text); return b
end
local body = new("ScrollingFrame"); body.Position = UDim2.new(0, 4, 0, 34); body.Size = UDim2.new(1, -8, 1, -38); body.BackgroundTransparency = 1; body.BorderSizePixel = 0; body.ScrollBarThickness = 4; body.AutomaticCanvasSize = Enum.AutomaticSize.Y; body.CanvasSize = UDim2.new(0, 0, 0, 0); body.Parent = main
local bodyLayout = new("UIListLayout"); bodyLayout.Padding = UDim.new(0, 5); bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder; bodyLayout.Parent = body
local function setLocked(v) locked = v; overlay.Active = not v; handle.Visible = not v; ovStroke.Enabled = not v; repaintAll() end
hdrBtn(-122, Color3.fromRGB(70, 110, 160), function() return locked and "🔒" or "🔓" end).MouseButton1Click:Connect(function() setLocked(not locked) end)
hdrBtn(-93, Color3.fromRGB(70, 130, 110), function() return shown and "👁" or "—" end).MouseButton1Click:Connect(function() shown = not shown; overlay.Visible = shown; repaintAll() end)
hdrBtn(-64, Color3.fromRGB(190, 140, 40), function() return body.Visible and "—" or "+" end).MouseButton1Click:Connect(function() body.Visible = not body.Visible; main.Size = UDim2.fromOffset(316, body.Visible and fullH or 32); repaintAll() end)
hdrBtn(-33, Color3.fromRGB(170, 55, 55), "X").MouseButton1Click:Connect(kill)

local order = 0
local function nextOrder() order = order + 1; return order end
local function makeRow(weights, h)
	local n, S = #weights, 0; for _, w in ipairs(weights) do S = S + w end
	local row = new("Frame"); row.Size = UDim2.new(1, -6, 0, h or 28); row.BackgroundTransparency = 1; row.LayoutOrder = nextOrder(); row.Parent = body
	local lay = new("UIListLayout"); lay.FillDirection = Enum.FillDirection.Horizontal; lay.Padding = UDim.new(0, 4); lay.SortOrder = Enum.SortOrder.LayoutOrder; lay.Parent = row
	local idx, R = 0, {}
	local function style(o)
		idx = idx + 1; local w = weights[idx] or 1
		o.Size = UDim2.new(w / S, -math.floor(4 * (n - 1) * w / S + 0.5), 1, 0); o.LayoutOrder = idx; o.BorderSizePixel = 0; o.TextColor3 = Color3.fromRGB(240, 240, 250); o.Font = Enum.Font.GothamBold; o.TextScaled = true; o.Parent = row; corner(o, 6)
		local tc = new("UITextSizeConstraint"); tc.MaxTextSize = 12; tc.MinTextSize = 7; tc.Parent = o
	end
	function R.btn(text, cb, col) local b = new("TextButton"); b.BackgroundColor3 = col or Color3.fromRGB(46, 50, 64); style(b); bindText(b, text); if cb then b.MouseButton1Click:Connect(cb) end; return b end
	function R.lbl(text, col) local l = new("TextLabel"); l.BackgroundColor3 = col or Color3.fromRGB(34, 36, 46); style(l); bindText(l, text); return l end
	function R.box(text) local t = new("TextBox"); t.BackgroundColor3 = Color3.fromRGB(38, 38, 46); style(t); t.ClearTextOnFocus = false; t.Text = text; return t end
	return R
end

urlBox = new("TextBox"); urlBox.Size = UDim2.new(1, -6, 0, 30); urlBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46); urlBox.BorderSizePixel = 0; urlBox.Text = ""; urlBox.ClearTextOnFocus = false; urlBox.TextColor3 = Color3.fromRGB(235, 235, 245); urlBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 135); urlBox.Font = Enum.Font.Gotham; urlBox.TextSize = 11; urlBox.TextXAlignment = Enum.TextXAlignment.Left; urlBox.LayoutOrder = nextOrder(); urlBox.Parent = body; corner(urlBox, 6)
painters[#painters + 1] = function() urlBox.PlaceholderText = tr("الصق رابط الصورة", "Paste image URL") end; painters[#painters]()

local r1 = makeRow({ 2, 1, 1 })
r1.btn(function() return tr("تحميل ▶", "LOAD ▶") end, doLoad, Color3.fromRGB(40, 130, 76))
local detailBox = r1.box("100")
detailBox.FocusLost:Connect(function()
	detail = math.clamp(math.floor(tonumber(detailBox.Text) or 100), 20, MAX_DETAIL); detailBox.Text = tostring(detail)
	if A.img then if cache.url and (cache.want or 0) < wantSize() then doLoad() else runAnalysis() end end
end)
r1.btn(function() return lang == "ar" and "EN" or "AR" end, function() lang = (lang == "ar") and "en" or "ar"; repaintAll(); refreshStep() end, Color3.fromRGB(80, 80, 95))

statusLbl = new("TextLabel"); statusLbl.Size = UDim2.new(1, -6, 0, 72); statusLbl.BackgroundColor3 = Color3.fromRGB(16, 16, 20); statusLbl.BorderSizePixel = 0; statusLbl.TextColor3 = Color3.fromRGB(160, 200, 255); statusLbl.Font = Enum.Font.Gotham; statusLbl.TextSize = 11; statusLbl.TextWrapped = true; statusLbl.ClipsDescendants = true; statusLbl.TextYAlignment = Enum.TextYAlignment.Top; statusLbl.LayoutOrder = nextOrder(); statusLbl.Parent = body; corner(statusLbl, 6)
log = function(m)
	m = tostring(m)
	if #m > 600 then
		local n = 600
		while n > 0 do local b = string.byte(m, n + 1); if b and b >= 128 and b < 192 then n = n - 1 else break end end
		m = string.sub(m, 1, n)
	end
	if statusLbl then pcall(function() statusLbl.Text = m end) end
end
log(tr("جاهز v7.1: الصق الرابط ثم تحميل.", "Ready v7.1: paste URL and LOAD."))

local r2 = makeRow({ 1, 2, 1 })
r2.btn("−", function() opacity = math.clamp(opacity - 0.05, 0.05, 1); applyView(); repaintAll() end)
r2.lbl(function() return tr("الشفافية ", "Opacity ") .. math.floor(opacity * 100 + 0.5) .. "%" end)
r2.btn("+", function() opacity = math.clamp(opacity + 0.05, 0.05, 1); applyView(); repaintAll() end)

local r2s = makeRow({ 1.3, 1 })
r2s.btn(function() local names = (lang == "ar") and { "عادية", "قوية", "بدون" } or { "normal", "strong", "off" }; return tr("حدّة: ", "Sharp: ") .. names[sharpIdx] end, function()
	if busy then return end
	sharpIdx = sharpIdx % #SHARP + 1; destroyEdit(); cache.asset, cache.lastAsset, cache.bigAsset = nil, nil, nil; repaintAll(); reapplyDisplay()
end, Color3.fromRGB(60, 90, 120))
r2s.btn(function() local names = (lang == "ar") and MODE_NAME_AR or MODE_NAME_EN; return tr("النوع: ", "Mode: ") .. names[MODES[modeIdx]] end, function() switchTo(modeIdx % #MODES + 1) end, Color3.fromRGB(100, 70, 150))

local r3 = makeRow({ 1, 1.6, 1 })
r3.btn(function() return tr("حجم −", "Size −") end, function() ovW = math.max(80, math.floor(ovW * 0.95)); applyOverlay() end)
r3.btn(function() return tr("⌖ ضبط تلقائي", "⌖ AUTO-FIT") end, autoFit, Color3.fromRGB(150, 100, 40))
r3.btn(function() return tr("حجم +", "Size +") end, function() ovW = math.floor(ovW * 1.05) + 1; applyOverlay() end)

local r4 = makeRow({ 1, 1, 1, 1 })
r4.btn("◀", function() ovX = ovX - 2; applyOverlay() end); r4.btn("▲", function() ovY = ovY - 2; applyOverlay() end)
r4.btn("▼", function() ovY = ovY + 2; applyOverlay() end); r4.btn("▶", function() ovX = ovX + 2; applyOverlay() end)

local r5 = makeRow({ 1, 1, 1 })
r5.btn(function() return tr("المنطقة: ", "Area: ") .. ((lang == "ar") and AREA_AR[areaIdx] or AREA_EN[areaIdx]) end, function() areaIdx = areaIdx % 3 + 1; applyView(); repaintAll(); if A.img then runAnalysis() end end, Color3.fromRGB(60, 90, 120))
local function setView(v) view = v; repaintAll(); spawnSafe(function() refreshLayers(); repaintAll() end) end
r5.btn(function() local names = (lang == "ar") and { "صورة", "خطوة", "حدود" } or { "IMAGE", "STEP", "EDGES" }; return tr("العرض: ", "View: ") .. names[view] end, function() setView(view % 3 + 1) end, Color3.fromRGB(100, 70, 150))
r5.btn(function() local n = GRIDS[gridIdx]; return tr("شبكة: ", "Grid: ") .. (n == 0 and tr("لا", "off") or (n .. "x" .. n)) end, function() gridIdx = gridIdx % #GRIDS + 1; buildGrid(); applyView(); repaintAll() end, Color3.fromRGB(70, 110, 100))

local r6 = makeRow({ 1, 1.2, 1 })
r6.btn(function() return tr("ألوان: ", "Colors: ") .. COLORS[colorsIdx] end, function() colorsIdx = colorsIdx % #COLORS + 1; repaintAll(); if A.img then runAnalysis() end end, Color3.fromRGB(46, 125, 90))
r6.btn(function() return tr("تجاهل الأبيض: ", "Skip white: ") .. (skipWhite and tr("نعم", "ON") or tr("لا", "OFF")) end, function() skipWhite = not skipWhite; repaintAll(); if A.img then runAnalysis() end end, Color3.fromRGB(80, 80, 95))
local guideBtn = r6.btn(function() return tr("لون الدليل", "Guide color") end, function() guideIdx = guideIdx % #GUIDES + 1; if view == 3 then refreshLayers() else buildGrid() end; repaintAll() end)
painters[#painters + 1] = function() guideBtn.BackgroundColor3 = GUIDES[guideIdx] end; painters[#painters]()

local r7 = makeRow({ 1, 1.2, 1 }, 32)
r7.btn(function() return tr("◀ السابق", "◀ PREV") end, function() gotoStep(curStep - 1, true) end, Color3.fromRGB(58, 84, 128))
stepCountLbl = r7.lbl("- / -")
r7.btn(function() return tr("التالي ▶", "NEXT ▶") end, function() gotoStep(curStep + 1, true) end, Color3.fromRGB(58, 84, 128))

local card = new("Frame"); card.Size = UDim2.new(1, -6, 0, 190); card.BackgroundColor3 = Color3.fromRGB(30, 30, 38); card.BorderSizePixel = 0; card.LayoutOrder = nextOrder(); card.Parent = body; corner(card, 8)
stepLbl = new("TextLabel"); stepLbl.BackgroundTransparency = 1; stepLbl.Position = UDim2.new(0, 6, 0, 4); stepLbl.Size = UDim2.new(1, -104, 1, -8); stepLbl.TextWrapped = true; stepLbl.RichText = true; stepLbl.TextYAlignment = Enum.TextYAlignment.Top; stepLbl.Font = Enum.Font.Gotham; stepLbl.TextSize = 12; stepLbl.TextColor3 = Color3.fromRGB(225, 225, 235); stepLbl.Parent = card
stepSwatch = new("TextLabel"); stepSwatch.Size = UDim2.fromOffset(86, 30); stepSwatch.Position = UDim2.new(1, -94, 0, 6); stepSwatch.BackgroundColor3 = Color3.fromRGB(60, 60, 60); stepSwatch.BorderSizePixel = 0; stepSwatch.Font = Enum.Font.GothamBold; stepSwatch.TextSize = 12; stepSwatch.Text = ""; stepSwatch.Parent = card; corner(stepSwatch, 6)
local refBox = new("Frame"); refBox.Size = UDim2.fromOffset(86, 90); refBox.Position = UDim2.new(1, -94, 0, 42); refBox.BackgroundColor3 = Color3.fromRGB(245, 245, 245); refBox.BorderSizePixel = 0; refBox.ClipsDescendants = true; refBox.Parent = card; corner(refBox, 8)
brushCircle = new("Frame"); brushCircle.AnchorPoint = Vector2.new(0.5, 0.5); brushCircle.Position = UDim2.fromScale(0.5, 0.5); brushCircle.Size = UDim2.fromOffset(10, 10); brushCircle.BorderSizePixel = 0; brushCircle.Visible = false; brushCircle.Parent = refBox
corner(brushCircle, 999); stroke(brushCircle, Color3.fromRGB(0, 0, 0), 1)

local r8 = makeRow({ 1, 1, 1 })
r8.btn(function() return tr("نسخ اللون", "Copy hex") end, function()
	local st = A.steps and A.steps[curStep]; if not st then return end
	local clip = setclipboard or toclipboard
	if clip then pcall(clip, st.hex); log(tr("تم نسخ ", "Copied ") .. st.hex) end
end, Color3.fromRGB(58, 84, 128))
r8.btn(function() return tr("عرض الخطوة", "Show step") end, function() gotoStep(curStep, true) end, Color3.fromRGB(100, 70, 150))
r8.btn(function() return tr("عرض الصورة", "Show image") end, function() setView(1) end, Color3.fromRGB(40, 130, 76))

paletteFrame = new("Frame"); paletteFrame.Size = UDim2.new(1, -6, 0, 36); paletteFrame.BackgroundTransparency = 1; paletteFrame.LayoutOrder = nextOrder(); paletteFrame.Parent = body
do local pg = new("UIGridLayout"); pg.CellSize = UDim2.fromOffset(32, 32); pg.CellPadding = UDim2.fromOffset(4, 4); pg.SortOrder = Enum.SortOrder.LayoutOrder; pg.Parent = paletteFrame end

--=========================================================
-- 12) الفرشاة السحرية (v7.1 محسّنة)
--=========================================================
local MAGIC_COLS = 110
Magic = {
	on = 0, down = false, px = 0, py = 0, buf = {}, lastCol = nil, lastSend = 0,
	vis = {}, visTok = 0, asked = false, mapKey = nil, building = false,
	queue = {}, sending = false,
	tc = nil, edge = nil, edgeTh = 0, cols = 0, rows = 0,
}

local function findPath(root, path)
	local cur = root
	for seg in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(seg) end
	return cur
end
for _, d in ipairs(RepStorage:GetDescendants()) do
	if d.Name == "DraftDrawing" and d:IsA("RemoteEvent") then draftEvent = d; break end
end
for _, p in ipairs({ "GameShared.DrawingCodec", "GalleryShared.DrawingCodec", "Shared.DrawingCodec" }) do
	local m = findPath(RepStorage, p)
	if m and m:IsA("ModuleScript") then
		codecMod = m
		local ok, res = pcall(require, m)
		if ok and type(res) == "table" then codecTbl = res; break end
	end
end
if codecTbl then
	if type(codecTbl.Pack) ~= "function" and type(codecTbl.PackDrawing) == "function" then codecTbl.Pack = codecTbl.PackDrawing end
	if type(codecTbl.Width) == "number" and codecTbl.Width >= 100 and codecTbl.Width <= 4000 then
		CANVAS.w = codecTbl.Width; CANVAS.h = CANVAS.w * 516 / 720
	end
end

if codecTbl and type(codecTbl.Pack) == "function" then
	oldPack = codecTbl.Pack
	local function wrap(drawing, ...)
		if alive and not Tpl.got and type(drawing) == "table" then
			local pointsKey, colorKey, sizeKey
			for k, v in pairs(drawing) do
				if type(v) == "table" and #v > 0 then
					local first = v[1]
					if (type(first) == "table" and ((first[1] and first[2]) or (first.x and first.y)))
						or typeof(first) == "Vector3" or typeof(first) == "Vector2" then
						pointsKey = k
					end
				end
				local tv = typeof(v)
				if tv == "Color3" then colorKey = k
				elseif type(v) == "table" and #v == 3 and type(v[1]) == "number" and not colorKey then colorKey = k end
				if type(v) == "number" and not sizeKey then
					local kl = string.lower(tostring(k))
					if kl:find("size") or kl:find("width") or kl:find("thick") or kl:find("brush") then sizeKey = k end
				end
			end
			if pointsKey then
				Tpl.got = true; Tpl.packFn = oldPack
				Tpl.pointsKey, Tpl.colorKey, Tpl.sizeKey = pointsKey, colorKey, sizeKey
				Tpl.pointEntry = drawing[pointsKey][1]
				Tpl.colorEntry = colorKey and drawing[colorKey]
				Tpl.sizeEntry = (sizeKey and drawing[sizeKey]) or 6
				local static = {}
				for k, v in pairs(drawing) do if k ~= pointsKey and k ~= colorKey and k ~= sizeKey then static[k] = v end end
				Tpl.static = static
				log(tr("✓ تم تعلّم تنسيق الخط", "✓ Stroke format learned"))
			end
		end
		return oldPack(drawing, ...)
	end
	wrappedPack = (typeof(newcclosure) == "function") and newcclosure(wrap) or wrap
	local ok = pcall(function() codecTbl.Pack = wrappedPack end)
	packHooked = ok
	if not ok and typeof(hookfunction) == "function" then
		packHooked = pcall(function() hookfunction(oldPack, wrappedPack) end)
	end
end

local pointT = 0
local function magicPointValue(x, y)
	pointT = pointT + 1
	local pe, tp = Tpl.pointEntry, typeof(Tpl.pointEntry)
	if tp == "Vector3" then return Vector3.new(x, y, 0) end
	if tp == "Vector2" then return Vector2.new(x, y) end
	if tp == "table" then
		if pe.x ~= nil or pe.X ~= nil then
			local p = {}
			if pe.x ~= nil then p.x = x end; if pe.y ~= nil then p.y = y end
			if pe.X ~= nil then p.X = x end; if pe.Y ~= nil then p.Y = y end
			if pe.t ~= nil then p.t = pointT end; if pe.T ~= nil then p.T = pointT end
			for k, v in pairs(pe) do if p[k] == nil then p[k] = v end end
			return p
		end
		return { x, y }
	end
	return { x, y }
end
local function magicColorValue(r, g, b)
	local c, tc = Tpl.colorEntry, typeof(Tpl.colorEntry)
	if tc == "Color3" then return Color3.fromRGB(r, g, b) end
	if tc == "table" then return (c[1] ~= nil) and { r / 255, g / 255, b / 255 } or { r = r, g = g, b = b } end
	if tc == "string" then
		local ri, gi, bi = math.floor(r + 0.5), math.floor(g + 0.5), math.floor(b + 0.5)
		return c:find("^#") and string.format("#%02X%02X%02X", ri, gi, bi) or string.format("%d,%d,%d", ri, gi, bi)
	end
	return Color3.fromRGB(r, g, b)
end

local function flushQueue()
	if Magic.sending then return end
	Magic.sending = true
	task.spawn(function()
		while alive and #Magic.queue > 0 do
			local item = table.remove(Magic.queue, 1)
			if item and draftEvent and Tpl.got and Tpl.packFn then
				local s = {}
				if Tpl.static then for k, v in pairs(Tpl.static) do s[k] = v end end
				if Tpl.pointsKey then s[Tpl.pointsKey] = item.pts end
				if Tpl.colorKey and item.cv then s[Tpl.colorKey] = item.cv end
				if Tpl.sizeKey then s[Tpl.sizeKey] = item.size end
				local okP, packed = pcall(Tpl.packFn, s)
				if okP then pcall(function() draftEvent:FireServer("draft", 2, packed) end) end
			end
			task.wait(0.03)
		end
		Magic.sending = false
	end)
end

local function magicSend(points, col, size)
	if not alive or #points < 1 then return end
	if not (Tpl.got and Tpl.packFn) then
		if not Magic.asked then Magic.asked = true; log(tr("ارسم خطاً يدوياً أولاً!", "Draw ONE manual stroke first!")) end
		return
	end
	if not draftEvent then return end
	local pts = {}
	for i = 1, #points do pts[i] = magicPointValue(points[i][1], points[i][2]) end
	local cv = col and magicColorValue(col[1], col[2], col[3]) or nil
	if #Magic.queue < 120 then
		Magic.queue[#Magic.queue + 1] = { pts = pts, cv = cv, size = size }
		flushQueue()
	end
end

buildMagicMaps = function()
	local img = A.img
	if not img then Magic.tc, Magic.edge, Magic.mapKey = nil, nil, nil; return end
	local fx, fy, fw, fh = region(img)
	local cols, rows = MAGIC_COLS, math.max(2, math.floor(MAGIC_COLS * CANVAS.h / CANVAS.w + 0.5))
	local key = ("%d:%dx%d:%d"):format(cache.imgId, cols, rows, areaIdx)
	if Magic.mapKey == key or Magic.building then return end
	Magic.building = true
	Magic.cols, Magic.rows = cols, rows
	local tc, lum, edge = {}, {}, {}
	local maxX, maxY = img.w - 1, img.h - 1
	for gy = 0, rows - 1 do
		local row, lrow = {}, {}
		tc[gy], lum[gy] = row, lrow
		local py = math.clamp(math.floor(fy * img.h + (gy + 0.5) * fh * img.h / rows), 0, maxY)
		for gx = 0, cols - 1 do
			local px = math.clamp(math.floor(fx * img.w + (gx + 0.5) * fw * img.w / cols), 0, maxX)
			local r, g, b, a = img.get(px, py); a = a or 255
			if a < 255 then
				local w = 255 - a
				r = (r * a + 255 * w) / 255; g = (g * a + 255 * w) / 255; b = (b * a + 255 * w) / 255
			end
			row[gx] = { r, g, b }; lrow[gx] = 0.299 * r + 0.587 * g + 0.114 * b
		end
		if gy % 12 == 0 then task.wait() end
	end
	local sum, cnt = 0, 0
	for gy = 0, rows - 1 do
		local erow = {}; edge[gy] = erow
		for gx = 0, cols - 1 do
			local l0 = lum[gy][gx]
			local dx = (gx + 1 < cols) and math.abs(l0 - lum[gy][gx + 1]) or 0
			local dy = (gy + 1 < rows) and math.abs(l0 - lum[gy + 1][gx]) or 0
			local s = dx + dy; erow[gx] = s; sum = sum + s; cnt = cnt + 1
		end
	end
	Magic.tc, Magic.edge = tc, edge
	Magic.edgeTh = math.clamp((sum / math.max(1, cnt)) * 0.9 + 12, 14, 60)
	Magic.mapKey = key; Magic.building = false
end

local function magicPtOnCanvas()
	local mx, my, ovH = Magic.px, Magic.py, ovW * CANVAS.h / CANVAS.w
	if mx < ovX or my < ovY or mx > ovX + ovW or my > ovY + ovH then return nil end
	return (mx - ovX) / ovW * CANVAS.w, (my - ovY) / ovH * CANVAS.h
end
local function magicCellOf(x, y)
	return math.clamp(math.floor(x / CANVAS.w * Magic.cols), 0, Magic.cols - 1),
		math.clamp(math.floor(y / CANVAS.h * Magic.rows), 0, Magic.rows - 1)
end
local function magicCellCenter(gx, gy)
	return ((gx + 0.5) / Magic.cols) * CANVAS.w, ((gy + 0.5) / Magic.rows) * CANVAS.h
end
local function magicColor(gx, gy)
	return (Magic.tc and Magic.tc[gy] and Magic.tc[gy][gx]) or { 255, 255, 255 }
end
local function magicIsWhite(c) return (c[1] + c[2] + c[3]) > 730 end
local function magicDist(a, b) return math.abs(a[1] - b[1]) + math.abs(a[2] - b[2]) + math.abs(a[3] - b[3]) end

local function magicFollow(gx, gy)
	local cols, rows = Magic.cols, Magic.rows
	local bx, by, bd = -1, -1, math.huge
	for dy = -3, 3 do
		for dx = -3, 3 do
			local nx, ny = gx + dx, gy + dy
			if nx >= 0 and nx < cols and ny >= 0 and ny < rows and Magic.edge[ny][nx] >= Magic.edgeTh then
				local d = dx * dx + dy * dy
				if d < bd then bd, bx, by = d, nx, ny end
			end
		end
	end
	if bx < 0 then return false end
	Magic.vis = {}
	local function mark(cy, cx) Magic.vis[cy] = Magic.vis[cy] or {}; Magic.vis[cy][cx] = true end
	local function seen(cy, cx) return Magic.vis[cy] and Magic.vis[cy][cx] end
	local pts, cxx, cyy = {}, bx, by
	mark(cyy, cxx)
	local col = magicColor(cxx, cyy)
	pts[#pts + 1] = { magicCellCenter(cxx, cyy) }
	for _ = 1, 18 do
		local bestX, bestY, bestS = -1, -1, 0
		for dy = -1, 1 do
			for dx = -1, 1 do
				if not (dx == 0 and dy == 0) then
					local nx, ny = cxx + dx, cyy + dy
					if nx >= 0 and nx < cols and ny >= 0 and ny < rows and not seen(ny, nx) and Magic.edge[ny][nx] >= Magic.edgeTh then
						if Magic.edge[ny][nx] > bestS then bestS, bestX, bestY = Magic.edge[ny][nx], nx, ny end
					end
				end
			end
		end
		if bestX < 0 then break end
		cxx, cyy = bestX, bestY; mark(cyy, cxx)
		pts[#pts + 1] = { magicCellCenter(cxx, cyy) }
	end
	if #pts < 2 then return false end
	if magicIsWhite(col) then col = { 35, 35, 40 } end
	magicSend(pts, col, math.max(1.5, CANVAS.w / cols * 0.45))
	return true
end

local function magicFlood(gx, gy)
	local base, cols, rows, tol = magicColor(gx, gy), Magic.cols, Magic.rows, 20
	local vis, queue, seen, count, hi = {}, { { gx, gy } }, {}, 0, 1
	vis[gy] = { [gx] = true }
	while hi <= #queue and count < 2200 do
		local cur = queue[hi]; hi = hi + 1
		local cx, cy = cur[1], cur[2]
		if magicDist(magicColor(cx, cy), base) <= tol then
			seen[cy] = seen[cy] or {}; seen[cy][cx] = true; count = count + 1
			for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
				local nx, ny = cx + d[1], cy + d[2]
				if nx >= 0 and nx < cols and ny >= 0 and ny < rows then
					vis[ny] = vis[ny] or {}
					if not vis[ny][nx] then vis[ny][nx] = true; queue[#queue + 1] = { nx, ny } end
				end
			end
		end
	end
	local sent, cellW = 0, CANVAS.w / cols
	for gy2 = 0, rows - 1 do
		local rowSeen = seen[gy2]
		if rowSeen then
			local gx2 = 0
			while gx2 < cols do
				if rowSeen[gx2] then
					local sr, sg, sb, n, pts = 0, 0, 0, 0, {}
					while gx2 < cols and rowSeen[gx2] and #pts < 26 do
						local c = magicColor(gx2, gy2)
						sr = sr + c[1]; sg = sg + c[2]; sb = sb + c[3]; n = n + 1
						pts[#pts + 1] = { magicCellCenter(gx2, gy2) }; gx2 = gx2 + 1
					end
					if n > 0 then
						magicSend(pts, { sr / n, sg / n, sb / n }, cellW * 1.25)
						sent = sent + 1
						if sent % 8 == 0 then task.wait(0.02) end
						if sent >= 48 then return count end
					end
				else gx2 = gx2 + 1 end
			end
		end
	end
	return count
end

local function pointerOverPanel(x, y)
	local p, s = main.AbsolutePosition, main.AbsoluteSize
	return x >= p.X and x <= p.X + s.X and y >= p.Y and y <= p.Y + s.Y
end

track(UIS.InputBegan:Connect(function(i)
	if not alive or Magic.on == 0 or not isPress(i) or not (A.img and Tpl.got) or not locked then return end
	if pointerOverPanel(i.Position.X, i.Position.Y) then return end
	Magic.down = true; Magic.buf = {}; Magic.lastCol = nil
	Magic.px, Magic.py = i.Position.X, i.Position.Y
end))
track(UIS.InputChanged:Connect(function(i)
	if not alive then return end
	if (i.UserInputType == Enum.UserInputType.MouseMovement and UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1))
		or i.UserInputType == Enum.UserInputType.Touch then
		Magic.px, Magic.py = i.Position.X, i.Position.Y
	end
end))
track(UIS.InputEnded:Connect(function(i)
	if not alive or not Magic.down or not isPress(i) then return end
	Magic.down = false
	if Magic.on == 2 and #Magic.buf <= 2 then
		local bx, by = magicPtOnCanvas()
		if bx and Magic.tc then
			local gx, gy = magicCellOf(bx, by)
			spawnSafe(function() local n = magicFlood(gx, gy); if n > 0 then log(tr("تعبئة: ", "Filled: ") .. n) end end)
		end
	end
	if #Magic.buf > 0 and Magic.lastCol then
		magicSend(Magic.buf, Magic.lastCol, math.max(1.5, CANVAS.w / Magic.cols * 1.25))
	end
	Magic.buf = {}
end))

track(RS.RenderStepped:Connect(function()
	if not alive or Magic.on == 0 or not Magic.down or not (A.img and Tpl.got) then return end
	if not (Magic.tc and Magic.edge) then return end
	local bx, by = magicPtOnCanvas(); if not bx then return end
	local gx, gy = magicCellOf(bx, by)
	local cellW = CANVAS.w / Magic.cols
	if Magic.on == 1 then
		local now = os.clock()
		if now - Magic.lastSend < 0.09 then return end
		if magicFollow(gx, gy) then Magic.lastSend = now end
	else
		local c = magicColor(gx, gy)
		if magicIsWhite(c) then
			if #Magic.buf > 0 and Magic.lastCol then magicSend(Magic.buf, Magic.lastCol, cellW * 1.25); Magic.buf = {} end
			return
		end
		local lp = Magic.buf[#Magic.buf]
		if not lp or (math.abs(lp[1] - bx) + math.abs(lp[2] - by) > cellW * 0.6) then
			if Magic.lastCol and magicDist(Magic.lastCol, c) > 70 and #Magic.buf > 2 then
				magicSend(Magic.buf, Magic.lastCol, cellW * 1.25); Magic.buf = {}
			end
			Magic.buf[#Magic.buf + 1] = { bx, by }; Magic.lastCol = { c[1], c[2], c[3] }
			if #Magic.buf >= 22 then magicSend(Magic.buf, { c[1], c[2], c[3] }, cellW * 1.25); Magic.buf = {} end
		end
	end
end))

local linesBtn, colorsBtn
local function paintMagicBtns()
	if linesBtn then linesBtn.BackgroundColor3 = (Magic.on == 1) and Color3.fromRGB(46, 140, 100) or Color3.fromRGB(46, 50, 64) end
	if colorsBtn then colorsBtn.BackgroundColor3 = (Magic.on == 2) and Color3.fromRGB(46, 140, 100) or Color3.fromRGB(46, 50, 64) end
end
setMagicMode = function(m)
	Magic.on = (Magic.on == m) and 0 or m
	Magic.buf = {}; Magic.lastCol = nil; paintMagicBtns()
	log(Magic.on == 0 and tr("الفرشاة: OFF", "Brush: OFF") or (Magic.on == 1 and tr("الخطوط: ON", "LINES: ON") or tr("الألوان: ON", "COLORS: ON")))
	repaintAll()
end
local r9 = makeRow({ 1, 1 }, 32)
linesBtn = r9.btn(function() return tr("✏️ الخطوط: ", "✏️ LINES: ") .. ((Magic.on == 1) and "ON ✓" or "OFF") end, function()
	if not (A.img and Tpl.got) then log(tr("ارسم خطاً يدوياً أولاً!", "Draw ONE manual stroke first!")); return end
	setMagicMode(1)
end)
colorsBtn = r9.btn(function() return tr("🎨 الألوان: ", "🎨 COLORS: ") .. ((Magic.on == 2) and "ON ✓" or "OFF") end, function()
	if not (A.img and Tpl.got) then log(tr("ارسم خطاً يدوياً أولاً!", "Draw ONE manual stroke first!")); return end
	setMagicMode(2)
end)
paintMagicBtns()

applyOverlay(); applyView(); refreshStep(); repaintAll()
print(("[DMP] v%s ready | draft=%s codec=%s hooked=%s"):format(VERSION, tostring(draftEvent ~= nil), tostring(codecTbl ~= nil), tostring(packHooked)))
