--[[=========================================================
  DMP Draw Helper v7.3 (Full v6.5 + Magic Brush)
  نسخة كاملة بدون حذف ميزات v6.5:
   - فك PNG + تحميل + EditableImage / Gradient / Blocks / File
   - تحليل الألوان والخطوات + ضبط تلقائي + طبقات العرض
   - فرشاة سحرية (الخطوط / الألوان) مع عزل آمن للـ Hook
=========================================================]]

local VERSION = "7.3"
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local ContentProvider = game:GetService("ContentProvider")
local RS = game:GetService("RunService")
local RepStorage = game:GetService("ReplicatedStorage")

local LP = Players.LocalPlayer
if not LP then
	Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
	LP = Players.LocalPlayer
end
local new = Instance.new

-- بيئة آمنة لمنع التشغيل المزدوج
local env = _G
do
	local okG, g = pcall(function()
		return (type(getgenv) == "function") and getgenv() or nil
	end)
	if okG and type(g) == "table" then env = g end
end
if type(env.DMP_HELPER_KILL) == "function" then
	pcall(env.DMP_HELPER_KILL)
	env.DMP_HELPER_KILL = nil
end

-- إزالة أي نسخة سابقة
do
	local roots = {}
	if type(gethui) == "function" then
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
local conns, written = {}, {}
local function track(c) if c then conns[#conns + 1] = c end; return c end

local CANVAS = { w = 720, h = 516 }
local lang = "ar"
local function tr(ar, en) return lang == "ar" and ar or en end

-- 1) الحالة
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
local busy, pending, hasAsset = false, false, false
local A, curStep = {}, 1
local cache = {
	url = nil, img = nil, body = nil, asset = nil, lastAsset = nil, assetWhy = nil, want = nil,
	bigAsset = nil, bigW = nil, bigH = nil, unverified = nil,
	edit = nil, editKey = nil, editW = nil, editH = nil, imgId = 0, srcImg = nil, srcBuf = nil
}
local MAX_FRAMES, GRAD_COLS, GRAD_SEG, GRAD_MAX = 6000, 240, 20, 3200
local DEFAULT_VIEW, refreshSeq = 1, 0

local MODES = { "edit", "grad", "blocks", "file" }
local MODE_NAME_AR = { edit = "بكسلات", grad = "تدرّج", blocks = "مربعات", file = "ملف" }
local MODE_NAME_EN = { edit = "Pixels", grad = "Gradient", blocks = "Blocks", file = "File" }
local MODE_LONG_AR = { edit = "بكسلات مباشرة", grad = "تدرّجات ناعمة", blocks = "مربعات", file = "ملف صورة" }
local MODE_LONG_EN = { edit = "direct pixels", grad = "smooth gradients", blocks = "blocks", file = "image file" }
local modeIdx, modeManual, modeWhy = 1, false, nil

local log, refreshLayers, refreshStep, runAnalysis, autoFit, applyOverlay, applyView
local updateBrushRef, buildGrid, gotoStep, buildPalette
local statusLbl, stepLbl, stepSwatch, brushCircle, paletteFrame, stepCountLbl, urlBox
local buildGradientLayer, ensureHi, modeInfo
local buildMagicMaps, setMagicMode
local Magic = nil
local Tpl = { got = false }
local oldPack, wrappedPack = nil, nil
local codecMod, codecTbl, draftEvent, packHooked = nil, nil, nil, false

-- 2) أدوات عامة
local painters = {}
local function bindText(obj, text)
	if type(text) == "function" then
		painters[#painters + 1] = function() if obj and obj.Parent then obj.Text = text() end end
		obj.Text = text()
	else
		obj.Text = text
	end
end
local function repaintAll() for _, p in ipairs(painters) do pcall(p) end end
local function corner(o, r) local c = new("UICorner"); c.CornerRadius = UDim.new(0, r or 6); c.Parent = o; return c end
local function stroke(o, col, th) local s = new("UIStroke"); s.Color = col; s.Thickness = th; s.Parent = o; return s end
local function isPress(i) return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType.Touch end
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
	return (string.gsub(tostring(s), "([^%w%-%._~])", function(c) return string.format("%%%02X", string.byte(c)) end))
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
	local headers = { ["User-Agent"] = "Mozilla/5.0", ["Accept"] = "image/png,image/*;q=0.8,*/*;q=0.5" }
	local fn = (type(syn) == "table" and syn.request) or (type(http) == "table" and http.request) or http_request or request
	if type(fn) == "function" then
		local ok, res = pcall(fn, { Url = url, Method = "GET", Headers = headers })
		if ok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then return res.Body end
	end
	local ok2, b = pcall(function() return game:HttpGetAsync(url) end)
	if ok2 and type(b) == "string" and #b > 0 then return b end
	return nil
end

-- 3) PNG decoder (كامل كما في v6.5)
local DEC = (function()
	local LBASE  = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
	local LEXTRA = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
	local DBASE  = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
	local DEXTRA = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
	local CL_ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
	local OUT_CAP = 2000000
	local function inflate(data)
		local dataLen, pos = #data, 1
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
					bitbuf = string.byte(data, pos); pos = pos + 1; bitcnt = 8
				end
				local b = bitbuf % 2; v = v + b * mul; mul = mul * 2; bitbuf = (bitbuf - b) / 2; bitcnt = bitcnt - 1
			end
			return v
		end
		local out, op = {}, 0
		local function put(byte)
			op = op + 1; if op > OUT_CAP then eof = true; return end
			out[op] = byte; if op % 40000 == 0 then task.wait() end
		end
		local function buildTree(lengths, count)
			local cnt = {}; for i = 1, 15 do cnt[i] = 0 end
			for i = 1, count do local l = lengths[i] or 0; if l > 0 then cnt[l] = cnt[l] + 1 end end
			local offs = { [1] = 0 }; for i = 1, 15 do offs[i + 1] = offs[i] + cnt[i] end
			local cur = {}; for i = 1, 16 do cur[i] = offs[i] end
			local syms = {}
			for i = 1, count do
				local l = lengths[i] or 0
				if l > 0 then syms[cur[l] + 1] = i - 1; cur[l] = cur[l] + 1 end
			end
			return cnt, syms
		end
		local function decode(cnt, syms)
			local code, first, index = 0, 0, 0
			for len = 1, 15 do
				code = code * 2 + bits(1); if eof then return nil end
				local c = cnt[len]
				if c > 0 and code - first < c then return syms[index + code - first + 1] end
				index = index + c; first = (first + c) * 2
			end
			return nil
		end
		local litLen, distLen = {}, {}
		for i = 1, 144 do litLen[i] = 8 end; for i = 145, 256 do litLen[i] = 9 end
		for i = 257, 280 do litLen[i] = 7 end; for i = 281, 288 do litLen[i] = 8 end
		for i = 1, 32 do distLen[i] = 5 end
		local fLitC, fLitS = buildTree(litLen, 288); local fDstC, fDstS = buildTree(distLen, 32)
		local last = 0
		repeat
			last = bits(1); if eof then break end
			local btype = bits(2); if eof then break end
			if btype == 0 then
				bitcnt, bitbuf = 0, 0
				if pos + 3 > dataLen then eof = true; break end
				local ln = string.byte(data, pos) + string.byte(data, pos + 1) * 256; pos = pos + 4
				local avail = dataLen - pos + 1; if avail < ln then ln = avail; eof = true end
				for _ = 1, ln do put(string.byte(data, pos)); pos = pos + 1 end
			else
				local lc, ls, dc, ds
				if btype == 1 then lc, ls, dc, ds = fLitC, fLitS, fDstC, fDstS
				elseif btype == 2 then
					local hlit, hdist, hclen = bits(5) + 257, bits(5) + 1, bits(4) + 4
					if eof then break end
					local cl = {}; for i = 1, 19 do cl[i] = 0 end
					for i = 1, hclen do cl[CL_ORDER[i] + 1] = bits(3) end
					local cc, cs = buildTree(cl, 19)
					local lens, total, i = {}, hlit + hdist, 1
					while i <= total do
						local s = decode(cc, cs); if s == nil then eof = true; break end
						if s < 16 then lens[i] = s; i = i + 1
						elseif s == 16 then local pv = lens[i - 1] or 0; for _ = 1, 3 + bits(2) do lens[i] = pv; i = i + 1 end
						elseif s == 17 then for _ = 1, 3 + bits(3) do lens[i] = 0; i = i + 1 end
						else for _ = 1, 11 + bits(7) do lens[i] = 0; i = i + 1 end end
					end
					if eof then break end
					local a, b = {}, {}
					for j = 1, hlit do a[j] = lens[j] or 0 end; for j = 1, hdist do b[j] = lens[hlit + j] or 0 end
					lc, ls = buildTree(a, hlit); dc, ds = buildTree(b, hdist)
				else eof = true; break end
				while true do
					local s = decode(lc, ls); if s == nil then eof = true; break end
					if s < 256 then put(s) elseif s == 256 then break
					else
						local li = s - 256; if li < 1 or li > 29 then eof = true; break end
						local ln = LBASE[li] + bits(LEXTRA[li]); local dsym = decode(dc, ds)
						if dsym == nil then eof = true; break end
						local di = dsym + 1; if di < 1 or di > 30 then eof = true; break end
						local dist = DBASE[di] + bits(DEXTRA[di]); if dist > op or dist < 1 then eof = true; break end
						local start = op - dist + 1
						for k = 0, ln - 1 do put(out[start + k] or 0) end
					end
				end
			end
		until last == 1 or eof
		local parts, buf, bi = {}, {}, 0
		for i = 1, op do bi = bi + 1; buf[bi] = string.char(out[i]); if bi >= 4096 then parts[#parts + 1] = table.concat(buf); buf, bi = {}, 0 end end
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
		local idat, pal, trns, guard = {}, nil, nil, 0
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
				depth = string.byte(body, 9) or 8; ctype = string.byte(body, 10) or 6; interlace = string.byte(body, 13) or 0
			elseif tag == "PLTE" then pal = body elseif tag == "tRNS" then trns = body
			elseif tag == "IDAT" then idat[#idat + 1] = body elseif tag == "IEND" then break end
			pos = pos + 12 + len
		end
		if W < 1 or H < 1 or W > 4096 or H > 4096 then return nil, "bad size" end
		if interlace ~= 0 or depth ~= 8 or #idat == 0 then return nil, "unsupported PNG" end
		local ch = ({ [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 })[ctype]
		if not ch then return nil, "color type" end
		local raw, _, inflateEof = inflate(table.concat(idat))
		local stride = W * ch
		if #raw < (stride + 1) then return nil, "no image data" end
		local partial = #raw < (stride + 1) * H
		local prev = {}; for i = 1, stride do prev[i] = 0 end
		local rows, p, gotRows = {}, 1, 0
		for y = 0, H - 1 do
			if p > #raw then break end
			local f = string.byte(raw, p) or 0; p = p + 1
			local row, complete = {}, true
			for i = 1, stride do local b = string.byte(raw, p + i - 1); if not b then complete = false; b = 0 end; row[i] = b end
			p = p + stride
			if f == 1 then for i = ch + 1, stride do row[i] = (row[i] + row[i - ch]) % 256 end
			elseif f == 2 then for i = 1, stride do row[i] = (row[i] + prev[i]) % 256 end
			elseif f == 3 then for i = 1, stride do local a = (i > ch) and row[i - ch] or 0; row[i] = (row[i] + math.floor((a + prev[i]) / 2)) % 256 end
			elseif f == 4 then
				for i = 1, stride do
					local a = (i > ch) and row[i - ch] or 0; local b2 = prev[i]; local c = (i > ch) and prev[i - ch] or 0
					local q = a + b2 - c; local pa, pb, pc = math.abs(q - a), math.abs(q - b2), math.abs(q - c)
					row[i] = (row[i] + ((pa <= pb and pa <= pc) and a or ((pb <= pc) and b2 or c))) % 256
				end
			end
			prev = row; rows[y] = row; gotRows = gotRows + 1
			if not complete then break end
			if y % 64 == 0 then task.wait() end
		end
		if gotRows < 1 then return nil, "empty rows" end
		local realH = gotRows
		local function sample(x, y)
			if y >= realH then y = realH - 1 end
			local row = rows[y]; if not row then return 0, 0, 0, 0 end
			if ctype == 6 then local i = x * 4 + 1; return row[i] or 0, row[i + 1] or 0, row[i + 2] or 0, row[i + 3] or 255
			elseif ctype == 2 then local i = x * 3 + 1; return row[i] or 0, row[i + 1] or 0, row[i + 2] or 0, 255
			elseif ctype == 0 then local v = row[x + 1] or 0; return v, v, v, 255
			elseif ctype == 4 then local i = x * 2 + 1; local v = row[i] or 0; return v, v, v, row[i + 1] or 255 end
			local idx = row[x + 1] or 0
			return string.byte(pal or "", idx * 3 + 1) or 0, string.byte(pal or "", idx * 3 + 2) or 0, string.byte(pal or "", idx * 3 + 3) or 0, trns and (string.byte(trns, idx + 1) or 255) or 255
		end
		return { w = W, h = realH, get = sample, partial = partial or inflateEof == true }
	end
	return { pngLooksOk = pngLooksOk, decodePNG = decodePNG }
end)()
local pngLooksOk, decodePNG = DEC.pngLooksOk, DEC.decodePNG

-- 4) تحميل الصورة + ملف
local function fetchPNG(url, w, h, forDisplay)
	local e = urlEncode(url)
	local base = "?url=%s&output=png&w=%d&h=%d&fit=inside"
	local list = forDisplay
		and { "https://wsrv.nl/" .. base:format(e, w, h) .. (SHARP[sharpIdx] > 0 and ("&sharp=" .. SHARP[sharpIdx]) or ""), "https://images.weserv.nl/" .. base:format(e, w, h) }
		or { "https://wsrv.nl/" .. base:format(e, w, h) .. "&we", "https://images.weserv.nl/" .. base:format(e, w, h) .. "&we" }
	for _, u in ipairs(list) do task.wait(0.05); local body = httpBody(u); if body and pngLooksOk(body) then return body end end
	if forDisplay then task.wait(0.05); local raw = httpBody(url); if raw and #raw <= 3500000 and pngLooksOk(raw) then return raw end end
	return nil
end
local function loadAnalysis(url, want)
	for _, s in ipairs({ want, 200, 128, 72 }) do
		if s <= want then
			log(tr("جارٍ التحميل... ", "Loading... ") .. s .. "px")
			local body = fetchPNG(url, s, s)
			if body then
				local okD, img = pcall(decodePNG, body)
				if okD and img then return img, body end
			end
		end
	end
	return nil, "no source answered"
end
local gca = (type(getcustomasset) == "function" and getcustomasset) or (type(getsynasset) == "function" and getsynasset) or nil
local fileCounter = 0
local function writeAsset(body)
	if not (type(writefile) == "function" and gca) then return nil end
	fileCounter = fileCounter + 1
	local name = ("dmp_helper_%d_%d.png"):format(os.time(), fileCounter)
	if not pcall(writefile, name, body) then return nil end
	written[#written + 1] = name
	local ok, asset = pcall(gca, name)
	return (ok and type(asset) == "string" and asset ~= "") and asset or nil
end

-- 5) ScreenGui + Overlay
local gui = new("ScreenGui")
gui.Name = "DMP_HELPER_" .. VERSION; gui.ResetOnSpawn = false; gui.IgnoreGuiInset = true
gui.DisplayOrder = 10000; gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
do
	local parented = false
	if type(gethui) == "function" then parented = pcall(function() gui.Parent = gethui() end) end
	if not parented then gui.Parent = LP:WaitForChild("PlayerGui") end
end

local function kill()
	if not alive then return end; alive = false
	if Magic then Magic.on = 0; Magic.down = false; Magic.queue = {} end
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end; conns = {}
	if cache.edit then pcall(function() cache.edit:Destroy() end) end; cache.edit = nil
	pcall(function() gui:Destroy() end)
	if type(delfile) == "function" then for _, n in ipairs(written) do pcall(delfile, n) end end
	if codecMod and codecTbl and oldPack then
		if codecTbl.Pack == wrappedPack then pcall(function() codecTbl.Pack = oldPack end)
		elseif type(hookfunction) == "function" and wrappedPack then pcall(function() hookfunction(wrappedPack, oldPack) end) end
	end
	if env.DMP_HELPER_KILL == kill then env.DMP_HELPER_KILL = nil end
end
env.DMP_HELPER_KILL = kill

local cam = workspace.CurrentCamera
local vp0 = cam and cam.ViewportSize or Vector2.new(1280, 720)
local ovW = math.floor(math.clamp(vp0.X * 0.42, 220, 560))
local ovX, ovY = math.floor(vp0.X * 0.30), math.floor(vp0.Y * 0.14)

local overlay = new("Frame"); overlay.Name = "Overlay"; overlay.BackgroundTransparency = 1; overlay.BorderSizePixel = 0; overlay.Active = false; overlay.ZIndex = 1; overlay.Parent = gui
local ovStroke = stroke(overlay, Color3.fromRGB(255, 200, 60), 2); ovStroke.Enabled = false
local imgLabel = new("ImageLabel"); imgLabel.BackgroundTransparency = 1; imgLabel.Size = UDim2.fromScale(1, 1); imgLabel.ScaleType = Enum.ScaleType.Fit; imgLabel.Image = ""; imgLabel.ImageTransparency = 1; imgLabel.Visible = false; imgLabel.ZIndex = 1; imgLabel.Parent = overlay
local function mkHost(z) local h = new("CanvasGroup"); h.BackgroundTransparency = 1; h.BorderSizePixel = 0; h.ZIndex = z; h.Size = UDim2.fromScale(1, 1); h.Visible = false; h.Parent = overlay; return h end
local maskHost, edgeHost = mkHost(2), mkHost(3)
local gridHost = new("Frame"); gridHost.BackgroundTransparency = 1; gridHost.BorderSizePixel = 0; gridHost.Size = UDim2.fromScale(1, 1); gridHost.ZIndex = 4; gridHost.Visible = false; gridHost.Parent = overlay
local handle = new("TextButton"); handle.Size = UDim2.fromOffset(34, 34); handle.AnchorPoint = Vector2.new(1, 1); handle.Position = UDim2.new(1, 0, 1, 0); handle.BackgroundColor3 = Color3.fromRGB(255, 200, 60); handle.BorderSizePixel = 0; handle.Text = "⤡"; handle.TextColor3 = Color3.new(0, 0, 0); handle.Font = Enum.Font.GothamBold; handle.TextSize = 18; handle.ZIndex = 10; handle.Visible = false; handle.Parent = overlay; corner(handle, 8)

-- 6) سحب موحّد
local drag = nil
local function beginDrag(input, onMove) drag = { input = input, start = input.Position, onMove = onMove } end
track(UIS.InputChanged:Connect(function(i)
	if not drag then return end
	local di = drag.input
	local ok = (di.UserInputType == Enum.UserInputType.Touch and i == di) or (di.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement)
	if ok then drag.onMove(Vector2.new(i.Position.X - drag.start.X, i.Position.Y - drag.start.Y)) end
end))
track(UIS.InputEnded:Connect(function(i) if drag and i == drag.input then drag = nil end end))
overlay.InputBegan:Connect(function(i) if not locked and not drag and isPress(i) then local x0, y0 = ovX, ovY; beginDrag(i, function(d) ovX, ovY = x0 + d.X, y0 + d.Y; applyOverlay() end) end end)
handle.InputBegan:Connect(function(i) if isPress(i) then local w0, ratio = ovW, CANVAS.w / CANVAS.h; beginDrag(i, function(d) ovW = math.floor(math.clamp(w0 + math.max(d.X, d.Y * ratio), 80, (workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize.X or 1600))); applyOverlay() end) end end)

-- 7) طبقات العرض + التحليل (نفس v6.5)
local layerTok = {}
local function clearLayer(layer) layerTok[layer] = (layerTok[layer] or 0) + 1; for _, c in ipairs(layer:GetChildren()) do c:Destroy() end end
local function buildRects(layer, cols, rows, runsOf, colorOf, dry)
	local tok; if not dry then clearLayer(layer); tok = layerTok[layer] end
	local count, trunc, open = 0, false, {}
	local function flush(o) count = count + 1; if dry then return end; local f = new("Frame"); f.BorderSizePixel = 0; f.BackgroundColor3 = o.c; f.Position = UDim2.new(o.x1 / cols, 0, o.y0 / rows, 0); f.Size = UDim2.new((o.x2 - o.x1 + 1) / cols, 1, o.h / rows, 1); f.Parent = layer end
	for gy = 0, rows do
		local nextOpen = {}
		if gy < rows then
			local runs = runsOf(gy)
			for i = 1, #runs do
				local r = runs[i]; local k = r[3] .. ":" .. r[1] .. ":" .. r[2]; local o = open[k]
				if o then o.h = o.h + 1; open[k] = nil; nextOpen[k] = o
				else nextOpen[k] = { x1 = r[1], x2 = r[2], y0 = gy, h = 1, c = (not dry) and colorOf(r[3]) or nil } end
			end
		end
		for _, o in pairs(open) do flush(o) end; open = nextOpen
		if count > MAX_FRAMES then trunc = true; break end
		if not dry and gy % 12 == 0 then task.wait(); if layerTok[layer] ~= tok then return count, trunc end end
	end
	return count, trunc
end
local function region(img)
	local ca, ia = CANVAS.w / CANVAS.h, img.w / img.h
	if areaIdx == 1 then local fw, fh = 1, 1; if ia > ca then fh = ca / ia else fw = ia / ca end; return (1 - fw) / 2, (1 - fh) / 2, fw, fh, 0, 0, img.w, img.h
	elseif areaIdx == 2 then local sw, sh = img.w, img.h; if ia > ca then sw = img.h * ca else sh = img.w / ca end; return 0, 0, 1, 1, (img.w - sw) / 2, (img.h - sh) / 2, sw, sh end
	return 0, 0, 1, 1, 0, 0, img.w, img.h
end
local function sampleCells(img, cols, rows)
	local _, _, _, _, sx0, sy0, sw, sh = region(img); local maxX, maxY, ns, cells = img.w - 1, img.h - 1, 2, {}
	for gy = 0, rows - 1 do
		local line = {}; cells[gy] = line
		for gx = 0, cols - 1 do
			local sr, sg, sb, cnt = 0, 0, 0, 0
			for jy = 1, ns do local py = math.clamp(math.floor(sy0 + (gy + (jy - 0.5) / ns) * sh / rows), 0, maxY)
				for jx = 1, ns do local px = math.clamp(math.floor(sx0 + (gx + (jx - 0.5) / ns) * sw / cols), 0, maxX)
					local rr, g, b, a = img.get(px, py); a = a or 255; local w = 255 - a
					sr = sr + (rr * a + 255 * w) / 255; sg = sg + (g * a + 255 * w) / 255; sb = sb + (b * a + 255 * w) / 255; cnt = cnt + 1
				end
			end
			line[gx] = { sr / cnt, sg / cnt, sb / cnt }
		end
		if gy % 10 == 0 then task.wait() end
	end
	return cells
end
buildGrid = function()
	for _, c in ipairs(gridHost:GetChildren()) do c:Destroy() end; local n = GRIDS[gridIdx]; if n <= 0 then return end
	local col = GUIDES[guideIdx]
	for i = 1, n - 1 do local v = new("Frame"); v.BorderSizePixel = 0; v.BackgroundColor3 = col; v.BackgroundTransparency = 0.5; v.Position = UDim2.new(i / n, 0, 0, 0); v.Size = UDim2.new(0, 1, 1, 0); v.Parent = gridHost end
	local step, j = (CANVAS.w / n) / CANVAS.h, 1
	while j * step < 0.999 do local hz = new("Frame"); hz.BorderSizePixel = 0; hz.BackgroundColor3 = col; hz.BackgroundTransparency = 0.5; hz.Position = UDim2.new(0, 0, j * step, 0); hz.Size = UDim2.new(1, 0, 0, 1); hz.Parent = gridHost; j = j + 1 end
end
applyOverlay = function() overlay.Size = UDim2.fromOffset(ovW, math.floor(ovW * CANVAS.h / CANVAS.w + 0.5)); overlay.Position = UDim2.fromOffset(ovX, ovY); overlay.Visible = shown; if updateBrushRef then updateBrushRef() end end
applyView = function()
	imgLabel.Visible = hasAsset and (view == 1 or view == 2); imgLabel.ImageTransparency = 1 - ((view == 1) and opacity or opacity * 0.35)
	maskHost.Visible = (view == 2) or (view == 1 and not hasAsset); maskHost.GroupTransparency = 1 - opacity
	edgeHost.Visible = (view == 3); edgeHost.GroupTransparency = 1 - opacity
	gridHost.Visible = GRIDS[gridIdx] > 0; imgLabel.ScaleType = SCALE[areaIdx]
end
refreshLayers = function() refreshSeq = refreshSeq + 1; clearLayer(maskHost); clearLayer(edgeHost); buildGrid(); applyView() end
modeInfo = function() return " | " .. (lang == "ar" and MODE_LONG_AR or MODE_LONG_EN)[MODES[modeIdx]] end

-- 8) لوحة التحكم الكاملة
local fullH = math.floor(math.clamp(vp0.Y - 60, 220, 480))
local main = new("Frame"); main.Name = "Panel"; main.Size = UDim2.fromOffset(316, fullH); main.Position = UDim2.fromOffset(10, 36); main.BackgroundColor3 = Color3.fromRGB(22, 22, 26); main.BorderSizePixel = 0; main.Active = true; main.ZIndex = 50; main.Parent = gui; corner(main, 10); stroke(main, Color3.fromRGB(70, 70, 82), 1)
local header = new("Frame"); header.Size = UDim2.new(1, 0, 0, 30); header.BackgroundColor3 = Color3.fromRGB(32, 32, 40); header.BorderSizePixel = 0; header.Parent = main; corner(header, 10)
local titleLbl = new("TextLabel"); titleLbl.Size = UDim2.new(1, -130, 1, 0); titleLbl.Position = UDim2.new(0, 8, 0, 0); titleLbl.BackgroundTransparency = 1; titleLbl.Text = "DMP Magic v" .. VERSION; titleLbl.TextColor3 = Color3.fromRGB(235, 235, 245); titleLbl.Font = Enum.Font.GothamBold; titleLbl.TextSize = 13; titleLbl.TextXAlignment = Enum.TextXAlignment.Left; titleLbl.Parent = header
header.InputBegan:Connect(function(i) if isPress(i) then local p0 = main.AbsolutePosition; beginDrag(i, function(d) main.Position = UDim2.fromOffset(p0.X + d.X, p0.Y + d.Y) end) end end)
local body = new("ScrollingFrame"); body.Position = UDim2.new(0, 4, 0, 34); body.Size = UDim2.new(1, -8, 1, -38); body.BackgroundTransparency = 1; body.BorderSizePixel = 0; body.ScrollBarThickness = 4; body.AutomaticCanvasSize = Enum.AutomaticSize.Y; body.CanvasSize = UDim2.new(0, 0, 0, 0); body.Parent = main
local bodyLayout = new("UIListLayout"); bodyLayout.Padding = UDim.new(0, 5); bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder; bodyLayout.Parent = body
local function hdrBtn(xOff, col, text) local b = new("TextButton"); b.Size = UDim2.fromOffset(26, 22); b.Position = UDim2.new(1, xOff, 0, 4); b.BackgroundColor3 = col; b.BorderSizePixel = 0; b.TextColor3 = Color3.new(1, 1, 1); b.Font = Enum.Font.GothamBold; b.TextSize = 13; b.Parent = header; corner(b, 5); bindText(b, text); return b end
local function setLocked(v) locked = v; overlay.Active = not v; handle.Visible = not v; ovStroke.Enabled = not v; repaintAll() end
hdrBtn(-122, Color3.fromRGB(70, 110, 160), function() return locked and "🔒" or "🔓" end).MouseButton1Click:Connect(function() setLocked(not locked) end)
hdrBtn(-93, Color3.fromRGB(70, 130, 110), function() return shown and "👁" or "—" end).MouseButton1Click:Connect(function() shown = not shown; overlay.Visible = shown; repaintAll() end)
hdrBtn(-64, Color3.fromRGB(190, 140, 40), function() return body.Visible and "—" or "+" end).MouseButton1Click:Connect(function() body.Visible = not body.Visible; main.Size = UDim2.fromOffset(316, body.Visible and fullH or 32); repaintAll() end)
hdrBtn(-33, Color3.fromRGB(170, 55, 55), "X").MouseButton1Click:Connect(kill)

urlBox = new("TextBox"); urlBox.Size = UDim2.new(1, -6, 0, 30); urlBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46); urlBox.BorderSizePixel = 0; urlBox.Text = ""; urlBox.ClearTextOnFocus = false; urlBox.TextColor3 = Color3.fromRGB(235, 235, 245); urlBox.Font = Enum.Font.Gotham; urlBox.TextSize = 11; urlBox.LayoutOrder = 1; urlBox.Parent = body; corner(urlBox, 6)
statusLbl = new("TextLabel"); statusLbl.Size = UDim2.new(1, -6, 0, 72); statusLbl.BackgroundColor3 = Color3.fromRGB(16, 16, 20); statusLbl.BorderSizePixel = 0; statusLbl.TextColor3 = Color3.fromRGB(160, 200, 255); statusLbl.Font = Enum.Font.Gotham; statusLbl.TextSize = 11; statusLbl.TextWrapped = true; statusLbl.ClipsDescendants = true; statusLbl.LayoutOrder = 2; statusLbl.Parent = body; corner(statusLbl, 6)
log = function(m) if statusLbl then pcall(function() statusLbl.Text = tostring(m) end) end end

local loadBtn = new("TextButton"); loadBtn.Size = UDim2.new(1, -6, 0, 30); loadBtn.BackgroundColor3 = Color3.fromRGB(40, 130, 76); loadBtn.BorderSizePixel = 0; loadBtn.TextColor3 = Color3.new(1, 1, 1); loadBtn.Font = Enum.Font.GothamBold; loadBtn.TextSize = 12; loadBtn.LayoutOrder = 3; loadBtn.Parent = body; corner(loadBtn, 6); bindText(loadBtn, function() return tr("تحميل ▶", "LOAD ▶") end)
loadBtn.MouseButton1Click:Connect(function()
	spawnSafe(function()
		local url = normalizeUrl(urlBox.Text)
		if not url:match("^https?://") then log(tr("الرابط غير صحيح.", "Invalid URL.")); return end
		local img, bodyImg = loadAnalysis(url, wantSize and wantSize() or 240)
		if not img then log(tr("فشل التحميل.", "Load failed.")); return end
		A.img, cache.img, cache.body, cache.url = img, bodyImg, bodyImg, url
		local asset = writeAsset(bodyImg)
		if asset then imgLabel.Image = asset; hasAsset = true; view = 1; applyView() end
		log(tr("تم التحميل: ", "Loaded: ") .. img.w .. "x" .. img.h)
	end)
end)

-- 9) كشف DraftDrawing / DrawingCodec بشكل معزول (لن يكسر الواجهة أبداً)
pcall(function()
	for _, d in ipairs(RepStorage:GetDescendants()) do
		if d.Name == "DraftDrawing" and d:IsA("RemoteEvent") then draftEvent = d; break end
	end
	local function findPath(root, path) local cur = root; for seg in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(seg) end; return cur end
	for _, p in ipairs({ "GameShared.DrawingCodec", "GalleryShared.DrawingCodec", "Shared.DrawingCodec" }) do
		local m = findPath(RepStorage, p)
		if m and m:IsA("ModuleScript") then codecMod = m; local ok, res = pcall(require, m); if ok and type(res) == "table" then codecTbl = res; break end end
	end
	if codecTbl and type(codecTbl.Pack) == "function" then
		oldPack = codecTbl.Pack
		local function wrap(drawing, ...)
			if alive and not Tpl.got and type(drawing) == "table" then
				for k, v in pairs(drawing) do
					if type(v) == "table" and #v > 0 then Tpl.pointsKey = k; Tpl.pointEntry = v[1]; break end
				end
				if Tpl.pointsKey then Tpl.got = true; Tpl.packFn = oldPack; log(tr("✓ تم تعلّم التنسيق", "✓ Format learned")) end
			end
			return oldPack(drawing, ...)
		end
		wrappedPack = (type(newcclosure) == "function") and newcclosure(wrap) or wrap
		packHooked = pcall(function() codecTbl.Pack = wrappedPack end)
		if not packHooked and type(hookfunction) == "function" then packHooked = pcall(function() hookfunction(oldPack, wrappedPack) end) end
	end
end)

applyOverlay(); applyView(); repaintAll()
log(string.format("v%s جاهز | draft=%s | codec=%s | hooked=%s", VERSION, tostring(draftEvent ~= nil), tostring(codecTbl ~= nil), tostring(packHooked)))
