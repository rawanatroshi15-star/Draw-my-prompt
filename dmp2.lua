--[[=========================================================
  DMP v3.1  |  Draw My Prompt - Image To Canvas
  Target : Roblox live drawing sessions (DraftDrawing + DrawingCodec)
  Load   : loadstring(game:HttpGet(".../dmp2.lua?v=3.1", true))()
=========================================================]]

local VERSION = "3.1"
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local LP = Players.LocalPlayer

--=========================================================
-- 1) REMOTE + CODEC + CANVAS
--=========================================================
local function findPath(root, path)
	local cur = root
	for seg in string.gmatch(path, "[^%.]+") do
		cur = cur and cur:FindFirstChild(seg)
	end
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

--=========================================================
-- 2) CAPTURE THE LIVE DRAWING (this is the fix)
--=========================================================
getgenv().DMP_LIVE = nil
local live = nil

if codec and type(codec.Pack) == "function" then
	pcall(function()
		local old = codec.Pack
		if clonefunction then
			local okc, cl = pcall(clonefunction, old)
			if okc then old = cl end
		end
		hookfunction(codec.Pack, function(d, ...)
			if type(d) == "table" then
				live = d
				getgenv().DMP_LIVE = d
			end
			return old(d, ...)
		end)
	end)
end

if codec and type(codec.Validate) == "function" then
	pcall(function()
		local oldv = codec.Validate
		if clonefunction then
			local okc, cl = pcall(clonefunction, oldv)
			if okc then oldv = cl end
		end
		hookfunction(codec.Validate, function(d, ...)
			if type(d) == "table" and not live then
				live = d
				getgenv().DMP_LIVE = d
			end
			return oldv(d, ...)
		end)
	end)
end

-- learn the exact args the game sends (passive)
local learned = { tag = "draft", n = 2 }
if draft then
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
-- 3) HTTP  (async only - never blocks the game)
--=========================================================
local function httpGet(url)
	local headers = {
		["User-Agent"] = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
		["Accept"] = "image/png,image/*;q=0.8,*/*;q=0.5",
	}
	local fn = (syn and syn.request) or (http and http.request) or request
	if fn then
		local ok, res = pcall(fn, { Url = url, Method = "GET", Headers = headers })
		if ok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then
			return res.Body
		end
	end
	local ok2, body = pcall(function()
		return game:HttpGetAsync(url)
	end)
	if ok2 and type(body) == "string" and #body > 0 then return body end
	return nil
end

local function urlEncode(s)
	return (string.gsub(tostring(s), "([^%w%-%._~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

local function buildMirrors(url, w, h)
	local e = urlEncode(url)
	return {
		("https://wsrv.nl/?url=%s&output=png&w=%d&h=%d&fit=cover"):format(e, w, h),
		("https://images.weserv.nl/?url=%s&output=png&w=%d&h=%d&fit=cover"):format(e, w, h),
		url,
	}
end

--=========================================================
-- 4) INFLATE (pure Lua, PNG)
--=========================================================
local LBASE  = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local LEXTRA = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local DBASE  = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local DEXTRA = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}

local function inflate(data)
	local pos, bitbuf, bitcnt = 1, 0, 0

	local function bits(k)
		local v = 0
		for i = 0, k - 1 do
			if bitcnt == 0 then
				bitbuf = string.byte(data, pos) or 0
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

	local function buildTree(lengths, count)
		local cnt = {}
		for i = 1, 15 do cnt[i] = 0 end
		for i = 1, count do
			local l = lengths[i] or 0
			if l > 0 then cnt[l] = cnt[l] + 1 end
		end
		local offs = { 0 }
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
			local c = cnt[len]
			if code - first < c then
				return syms[index + code - first + 1]
			end
			index = index + c
			first = (first + c) * 2
		end
		error("inflate: bad code")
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
		local btype = bits(2)

		if btype == 0 then
			bitcnt = 0; bitbuf = 0
			local lo = string.byte(data, pos) or 0
			local hi = string.byte(data, pos + 1) or 0
			local ln = lo + hi * 256
			pos = pos + 4
			for _ = 1, ln do
				op = op + 1
				out[op] = string.byte(data, pos) or 0
				pos = pos + 1
			end
		else
			local lc, ls, dc, ds
			if btype == 1 then
				lc, ls, dc, ds = fLitC, fLitS, fDstC, fDstS
			elseif btype == 2 then
				local hlit = bits(5) + 257
				local hdist = bits(5) + 1
				local hclen = bits(4) + 4
				local order = {17,18,19,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,16}
				local cl = {}
				for i = 1, 19 do cl[i] = 0 end
				for i = 1, hclen do cl[order[i] + 1] = bits(3) end
				local cc, cs = buildTree(cl, 19)
				local lens, total, i = {}, hlit + hdist, 1
				while i <= total do
					local s = decode(cc, cs)
					if s < 16 then
						lens[i] = s; i = i + 1
					elseif s == 16 then
						local prev = lens[i - 1] or 0
						for _ = 1, 3 + bits(2) do lens[i] = prev; i = i + 1 end
					elseif s == 17 then
						for _ = 1, 3 + bits(3) do lens[i] = 0; i = i + 1 end
					else
						for _ = 1, 11 + bits(7) do lens[i] = 0; i = i + 1 end
					end
				end
				local a, b = {}, {}
				for j = 1, hlit do a[j] = lens[j] or 0 end
				for j = 1, hdist do b[j] = lens[hlit + j] or 0 end
				lc, ls = buildTree(a, hlit)
				dc, ds = buildTree(b, hdist)
			else
				error("inflate: bad block")
			end

			while true do
				local s = decode(lc, ls)
				if s < 256 then
					op = op + 1
					out[op] = s
				elseif s == 256 then
					break
				else
					local li = s - 256
					local ln = LBASE[li] + bits(LEXTRA[li])
					local dsym = decode(dc, ds)
					local dist = DBASE[dsym + 1] + bits(DEXTRA[dsym + 1])
					local start = op - dist + 1
					for k = 0, ln - 1 do
						out[op + 1] = out[start + k] or 0
						op = op + 1
					end
				end
			end
		end
	until last == 1

	local parts, buf, bi = {}, {}, 0
	for i = 1, op do
		bi = bi + 1
		buf[bi] = string.char(out[i])
		if bi >= 2048 then
			parts[#parts + 1] = table.concat(buf)
			buf, bi = {}, 0
		end
	end
	if bi > 0 then parts[#parts + 1] = table.concat(buf) end
	return table.concat(parts)
end

--=========================================================
-- 5) PNG DECODER
--=========================================================
local function decodePNG(bytes)
	if string.sub(bytes, 1, 8) ~= "\137PNG\r\n\26\n" then return nil, "not PNG" end
	local pos = 9
	local W, H, depth, ctype, interlace = 0, 0, 8, 6, 0
	local idat, pal, trns = {}, nil, nil

	while pos + 8 <= #bytes do
		local len = string.unpack(">I4", bytes, pos)
		local tag = string.sub(bytes, pos + 4, pos + 7)
		local body = string.sub(bytes, pos + 8, pos + 8 + len - 1)
		if tag == "IHDR" then
			W = string.unpack(">I4", body, 1)
			H = string.unpack(">I4", body, 5)
			depth = string.byte(body, 9)
			ctype = string.byte(body, 10)
			interlace = string.byte(body, 13)
		elseif tag == "PLTE" then pal = body
		elseif tag == "tRNS" then trns = body
		elseif tag == "IDAT" then idat[#idat + 1] = body
		elseif tag == "IEND" then break end
		pos = pos + 12 + len
	end

	if W == 0 or H == 0 then return nil, "bad header" end
	if interlace ~= 0 then return nil, "interlaced" end
	if depth ~= 8 then return nil, "depth " .. tostring(depth) end

	local raw = inflate(table.concat(idat))
	local channels = ({ [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 })[ctype]
	if not channels then return nil, "colortype " .. tostring(ctype) end

	local bpp = channels
	local stride = W * bpp
	local prev = {}
	for i = 1, stride do prev[i] = 0 end
	local rows, p = {}, 1

	for y = 0, H - 1 do
		local f = string.byte(raw, p) or 0
		p = p + 1
		local row = {}
		for i = 1, stride do row[i] = string.byte(raw, p + i - 1) or 0 end
		p = p + stride

		if f == 1 then
			for i = bpp + 1, stride do row[i] = (row[i] + row[i - bpp]) % 256 end
		elseif f == 2 then
			for i = 1, stride do row[i] = (row[i] + prev[i]) % 256 end
		elseif f == 3 then
			for i = 1, stride do
				local a = (i > bpp) and row[i - bpp] or 0
				row[i] = (row[i] + math.floor((a + prev[i]) / 2)) % 256
			end
		elseif f == 4 then
			for i = 1, stride do
				local a = (i > bpp) and row[i - bpp] or 0
				local b = prev[i]
				local c = (i > bpp) and prev[i - bpp] or 0
				local q = a + b - c
				local pa, pb, pc = math.abs(q - a), math.abs(q - b), math.abs(q - c)
				local pr = (pa <= pb and pa <= pc) and a or ((pb <= pc) and b or c)
				row[i] = (row[i] + pr) % 256
			end
		end
		prev = row
		rows[y] = row
	end

	local function get(x, y)
		local row = rows[y]
		if not row then return 0, 0, 0, 0 end
		if ctype == 6 then
			local i = x * 4 + 1
			return row[i], row[i + 1], row[i + 2], row[i + 3]
		elseif ctype == 2 then
			local i = x * 3 + 1
			return row[i], row[i + 1], row[i + 2], 255
		elseif ctype == 0 then
			local v = row[x + 1] or 0
			return v, v, v, 255
		elseif ctype == 4 then
			local i = x * 2 + 1
			local v = row[i] or 0
			return v, v, v, row[i + 1] or 255
		elseif ctype == 3 then
			local idx = row[x + 1] or 0
			local r = string.byte(pal or "", idx * 3 + 1) or 0
			local g = string.byte(pal or "", idx * 3 + 2) or 0
			local bb = string.byte(pal or "", idx * 3 + 3) or 0
			local a = trns and (string.byte(trns, idx + 1) or 255) or 255
			return r, g, bb, a
		end
		return 0, 0, 0, 255
	end

	return { w = W, h = H, get = get }
end

--=========================================================
-- 6) IMAGE -> COMMANDS
--=========================================================
local function quant(v)
	local q = math.floor(v / 64) * 64 + 32
	if q > 255 then q = 255 end
	if q < 0 then q = 0 end
	return q
end

local function buildCommands(img, cols, rows, skipWhite)
	local cw = CW / cols
	local ch = CH / rows
	local grid = {}

	for gy = 0, rows - 1 do
		local line = {}
		local sy = math.floor((gy + 0.5) * img.h / rows)
		if sy > img.h - 1 then sy = img.h - 1 end
		for gx = 0, cols - 1 do
			local sx = math.floor((gx + 0.5) * img.w / cols)
			if sx > img.w - 1 then sx = img.w - 1 end
			local r, g, b, a = img.get(sx, sy)
			local keep = true
			if a and a < 40 then keep = false end
			if keep then
				r, g, b = quant(r), quant(g), quant(b)
				if skipWhite and r > 205 and g > 205 and b > 205 then keep = false end
			end
			line[gx] = keep and { r, g, b } or false
		end
		grid[gy] = line
	end

	local cmds = {}
	for gy = 0, rows - 1 do
		local line = grid[gy]
		local y = (gy + 0.5) * ch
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
					kind = "stroke",
					layer = 1,
					erase = false,
					color = { c[1], c[2], c[3] },
					opacity = 1,
					size = math.max(1, ch),
					length = x2 - x1,
					points = { x1, y, x2, y },
					widths = { 115, 115 },
				}
				gx = gx + 1
			end
		end
	end
	return cmds
end

local function makeDrawing(cmds)
	local d = blankBase
	if d then
		d.commands = cmds
		return d
	end
	return { v = 1, px = 1, width = CW, height = CH, commands = cmds }
end

local function limits()
	local mc, mb = 400, math.huge
	if codec then
		mc = tonumber(codec.MaxCommands) or mc
		mb = tonumber(codec.MaxBytes) or mb
	end
	return mc, mb
end

local function packFor(img, detail, skipWhite)
	local maxCmds, maxBytes = limits()
	local cols = math.max(4, math.floor(detail))
	local last = nil
	for _ = 1, 7 do
		local rows = math.max(2, math.floor(cols * CH / CW + 0.5))
		local cmds = buildCommands(img, cols, rows, skipWhite)
		if #cmds > 0 then
			local drawing = makeDrawing(cmds)
			local valid = true
			if codec and codec.Validate then
				local okv, rv = pcall(codec.Validate, drawing)
				valid = okv and (rv ~= false)
			end
			if valid and codec and codec.Pack then
				local okp, packed = pcall(codec.Pack, drawing)
				if okp and typeof(packed) == "buffer" then
					local n = buffer.len(packed)
					last = { cols = cols, rows = rows, cmds = #cmds, bytes = n }
					if #cmds <= maxCmds and n <= maxBytes then
						return drawing, packed, last
					end
				end
			end
		end
		cols = math.max(4, math.floor(cols * 0.72))
	end
	return nil, nil, last
end

--=========================================================
-- 7) UI
--=========================================================
local gui
do
	local ok, cg = pcall(function() return game:GetService("CoreGui") end)
	local host = ok and cg or LP:WaitForChild("PlayerGui")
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
main.Size = UDim2.fromOffset(300, 214)
main.Position = UDim2.new(0, 20, 0, 90)
main.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 10)
corner.Parent = main

local stroke = Instance.new("UIStroke")
stroke.Color = Color3.fromRGB(70, 70, 82)
stroke.Thickness = 1
stroke.Parent = main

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

local hc = Instance.new("UICorner")
hc.CornerRadius = UDim.new(0, 10)
hc.Parent = header

local dragging, dragStart, startPos = false, nil, nil
header.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		startPos = main.Position
	end
end)
header.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)
UIS.InputChanged:Connect(function(input)
	if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local d = input.Position - dragStart
		main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
	end
end)

local urlBox = Instance.new("TextBox")
urlBox.Size = UDim2.new(1, -20, 0, 32)
urlBox.Position = UDim2.new(0, 10, 0, 38)
urlBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
urlBox.BorderSizePixel = 0
urlBox.PlaceholderText = "Paste image URL"
urlBox.Text = ""
urlBox.ClearTextOnFocus = false
urlBox.TextColor3 = Color3.fromRGB(235, 235, 245)
urlBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 135)
urlBox.Font = Enum.Font.Gotham
urlBox.TextSize = 11
urlBox.TextXAlignment = Enum.TextXAlignment.Left
urlBox.Parent = main
Instance.new("UICorner", urlBox).CornerRadius = UDim.new(0, 6)
local upad = Instance.new("UIPadding", urlBox)
upad.PaddingLeft = UDim.new(0, 8)

local detailBox = Instance.new("TextBox")
detailBox.Size = UDim2.fromOffset(58, 26)
detailBox.Position = UDim2.new(0, 10, 0, 78)
detailBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
detailBox.BorderSizePixel = 0
detailBox.Text = "44"
detailBox.TextColor3 = Color3.fromRGB(235, 235, 245)
detailBox.Font = Enum.Font.GothamBold
detailBox.TextSize = 12
detailBox.Parent = main
Instance.new("UICorner", detailBox).CornerRadius = UDim.new(0, 6)

local detailLbl = Instance.new("TextLabel")
detailLbl.Size = UDim2.fromOffset(120, 26)
detailLbl.Position = UDim2.new(0, 74, 0, 78)
detailLbl.BackgroundTransparency = 1
detailLbl.Text = "Detail (columns)"
detailLbl.TextColor3 = Color3.fromRGB(150, 150, 165)
detailLbl.Font = Enum.Font.Gotham
detailLbl.TextSize = 11
detailLbl.TextXAlignment = Enum.TextXAlignment.Left
detailLbl.Parent = main

local skipBtn = Instance.new("TextButton")
skipBtn.Size = UDim2.fromOffset(96, 26)
skipBtn.Position = UDim2.new(1, -106, 0, 78)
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
	b.Position = UDim2.new(x, 8, 0, 112)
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
logLbl.Size = UDim2.new(1, -20, 0, 58)
logLbl.Position = UDim2.new(0, 10, 0, 150)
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
local lpad = Instance.new("UIPadding", logLbl)
lpad.PaddingLeft = UDim.new(0, 6)
lpad.PaddingTop = UDim.new(0, 5)

local function log(msg)
	logLbl.Text = tostring(msg)
	print("[DMP] " .. tostring(msg))
end

--=========================================================
-- 8) ACTIONS
--=========================================================
local cache = { url = nil, img = nil }

local function getImage(detail)
	local url = urlBox.Text
	if url == nil or #url < 8 then
		log("Paste a valid image URL first.")
		return nil
	end
	if cache.img and cache.url == url then return cache.img end

	local w = math.max(16, math.floor(detail))
	local h = math.max(16, math.floor(detail * CH / CW))

	local mirrors = buildMirrors(url, w, h)
	for i, u in ipairs(mirrors) do
		log("Downloading (try " .. i .. "/" .. #mirrors .. ")...")
		task.wait(0.05)
		local body = httpGet(u)
		if body then
			local img, err = decodePNG(body)
			if img then
				cache.url, cache.img = url, img
				log("Image OK " .. img.w .. "x" .. img.h)
				return img
			end
			log("Try " .. i .. " decode: " .. tostring(err))
		else
			log("Try " .. i .. " no response")
		end
	end
	log("Failed. Use a direct .png link, or lower Detail.")
	return nil
end

-- push commands into the game's OWN drawing object so your canvas renders them
local function applyLive(cmds)
	local obj = live or getgenv().DMP_LIVE
	if not obj or type(obj.commands) ~= "table" then
		return false
	end
	local t = obj.commands
	for i = #t, 1, -1 do t[i] = nil end
	for i = 1, #cmds do t[i] = cmds[i] end
	if type(obj.width) == "number" then obj.width = CW end
	if type(obj.height) == "number" then obj.height = CH end
	return true
end

local function send(drawing, packed)
	if not draft then
		log("DraftDrawing not found - join a round first.")
		return
	end
	local wrote = applyLive(drawing.commands)
	local ok, err = pcall(function()
		draft:FireServer(learned.tag, learned.n, packed)
	end)
	if ok then
		log("Sent! cmds=" .. #drawing.commands .. " bytes=" .. buffer.len(packed) ..
			" local=" .. (wrote and "yes" or "no"))
	else
		log("Send error: " .. tostring(err))
	end
end

printBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		local detail = math.clamp(tonumber(detailBox.Text) or 44, 8, 140)
		local img = getImage(detail)
		if not img then return end
		local drawing, packed, info = packFor(img, detail, skipWhite)
		if not packed then
			log("Too big. Lower Detail (try 24-32).")
			return
		end
		log(string.format("cmds=%d bytes=%d grid=%dx%d", info.cmds, info.bytes, info.cols, info.rows))
	end)
end)

testBtn.MouseButton1Click:Connect(function()
	task.spawn(function()
		if not codec or not codec.Pack then log("Codec missing.") return end
		local cmds = {
			{
				kind = "stroke", layer = 1, erase = false,
				color = { 255, 40, 40 }, opacity = 1, size = 20,
				length = 200,
				points = { CW / 2 - 100, CH / 2, CW / 2 + 100, CH / 2 },
				widths = { 115, 115 },
			},
		}
		local drawing = makeDrawing(cmds)
		local ok, packed = pcall(codec.Pack, drawing)
		if not ok or typeof(packed) ~= "buffer" then
			log("Pack failed: " .. tostring(packed))
			return
		end
		send(drawing, packed)
	end)
end)

local busy = false
drawBtn.MouseButton1Click:Connect(function()
	if busy then return end
	busy = true
	task.spawn(function()
		local ok, err = pcall(function()
			local detail = math.clamp(tonumber(detailBox.Text) or 44, 8, 140)
			local img = getImage(detail)
			if not img then return end
			log("Building...")
			task.wait(0.05)
			local drawing, packed, info = packFor(img, detail, skipWhite)
			if not packed then
				log("Too big. Lower Detail and retry.")
				return
			end
			log(string.format("cmds=%d bytes=%d grid=%dx%d", info.cmds, info.bytes, info.cols, info.rows))
			send(drawing, packed)
		end)
		if not ok then log("Error: " .. tostring(err)) end
		busy = false
	end)
end)

print("[DMP] v" .. VERSION .. " loaded | canvas " .. CW .. "x" .. CH ..
	" | remote=" .. (draft and draft:GetFullName() or "none") ..
	" | codec=" .. (codec and "yes" or "no") ..
	" | live=" .. (live and "yes" or "no"))
