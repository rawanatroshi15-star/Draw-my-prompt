--[[=========================================================
  DMP Draw Helper v7.2 (Trace + Magic Brush)
  إصلاح عدم ظهور القائمة في Delta Mobile:
   - عزل الـ hook والـ require داخل pcall مستقل حتى لا يوقف الواجهة
   - فحص آمن لـ getgenv / gethui / PlayerGui
   - طباعة رسالة واضحة إذا فشل جزء معيّن
=========================================================]]

local VERSION = "7.2"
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

-- منع التشغيل المزدوج بشكل آمن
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

-- حذف أي نسخة قديمة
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
local conns = {}
local written = {}
local function track(c)
	if c then conns[#conns + 1] = c end
	return c
end

local CANVAS = { w = 720, h = 516 }
local lang = "ar"
local function tr(ar, en) return lang == "ar" and ar or en end

-- الحالة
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

-- أدوات عامة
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
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType.Touch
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

-- ScreenGui (يُنشأ أولاً لضمان ظهور القائمة دائماً)
local gui = new("ScreenGui")
gui.Name = "DMP_HELPER_" .. VERSION
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 10000
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
do
	local parented = false
	if type(gethui) == "function" then
		parented = pcall(function() gui.Parent = gethui() end)
	end
	if not parented then
		gui.Parent = LP:WaitForChild("PlayerGui")
	end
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
	if type(delfile) == "function" then
		for _, n in ipairs(written) do pcall(delfile, n) end
	end
	if codecMod and codecTbl and oldPack then
		if codecTbl.Pack == wrappedPack then
			pcall(function() codecTbl.Pack = oldPack end)
		elseif type(hookfunction) == "function" and wrappedPack then
			pcall(function() hookfunction(wrappedPack, oldPack) end)
		end
	end
	if env.DMP_HELPER_KILL == kill then env.DMP_HELPER_KILL = nil end
	print("[DMP] Draw Helper closed")
end
env.DMP_HELPER_KILL = kill

-- لوحة التحكم (تُبنى فوراً لتظهر حتى لو كان هناك خطأ في الـ Codec)
local cam = workspace.CurrentCamera
local vp0 = cam and cam.ViewportSize or Vector2.new(1280, 720)
local fullH = math.floor(math.clamp(vp0.Y - 60, 220, 480))

local main = new("Frame")
main.Name = "Panel"
main.Size = UDim2.fromOffset(316, fullH)
main.Position = UDim2.fromOffset(10, 36)
main.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
main.BorderSizePixel = 0
main.Active = true
main.ZIndex = 50
main.Parent = gui
corner(main, 10)
stroke(main, Color3.fromRGB(70, 70, 82), 1)

local header = new("Frame")
header.Size = UDim2.new(1, 0, 0, 30)
header.BackgroundColor3 = Color3.fromRGB(32, 32, 40)
header.BorderSizePixel = 0
header.Parent = main
corner(header, 10)

local titleLbl = new("TextLabel")
titleLbl.Size = UDim2.new(1, -130, 1, 0)
titleLbl.Position = UDim2.new(0, 8, 0, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.Text = "DMP Magic v" .. VERSION
titleLbl.TextColor3 = Color3.fromRGB(235, 235, 245)
titleLbl.Font = Enum.Font.GothamBold
titleLbl.TextSize = 13
titleLbl.TextXAlignment = Enum.TextXAlignment.Left
titleLbl.Parent = header

local body = new("ScrollingFrame")
body.Position = UDim2.new(0, 4, 0, 34)
body.Size = UDim2.new(1, -8, 1, -38)
body.BackgroundTransparency = 1
body.BorderSizePixel = 0
body.ScrollBarThickness = 4
body.AutomaticCanvasSize = Enum.AutomaticSize.Y
body.CanvasSize = UDim2.new(0, 0, 0, 0)
body.Parent = main

local bodyLayout = new("UIListLayout")
bodyLayout.Padding = UDim.new(0, 5)
bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder
bodyLayout.Parent = body

statusLbl = new("TextLabel")
statusLbl.Size = UDim2.new(1, -6, 0, 72)
statusLbl.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
statusLbl.BorderSizePixel = 0
statusLbl.TextColor3 = Color3.fromRGB(160, 200, 255)
statusLbl.Font = Enum.Font.Gotham
statusLbl.TextSize = 11
statusLbl.TextWrapped = true
statusLbl.ClipsDescendants = true
statusLbl.TextYAlignment = Enum.TextYAlignment.Top
statusLbl.LayoutOrder = 1
statusLbl.Parent = body
corner(statusLbl, 6)

log = function(m)
	m = tostring(m)
	if #m > 600 then
		local n = 600
		while n > 0 do
			local b = string.byte(m, n + 1)
			if b and b >= 128 and b < 192 then n = n - 1 else break end
		end
		m = string.sub(m, 1, n)
	end
	if statusLbl then pcall(function() statusLbl.Text = m end) end
end

local function hdrBtn(xOff, col, text)
	local b = new("TextButton")
	b.Size = UDim2.fromOffset(26, 22)
	b.Position = UDim2.new(1, xOff, 0, 4)
	b.BackgroundColor3 = col
	b.BorderSizePixel = 0
	b.TextColor3 = Color3.new(1, 1, 1)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 13
	b.Parent = header
	corner(b, 5)
	bindText(b, text)
	return b
end

hdrBtn(-64, Color3.fromRGB(190, 140, 40), function() return body.Visible and "—" or "+" end).MouseButton1Click:Connect(function()
	body.Visible = not body.Visible
	main.Size = UDim2.fromOffset(316, body.Visible and fullH or 32)
	repaintAll()
end)
hdrBtn(-33, Color3.fromRGB(170, 55, 55), "X").MouseButton1Click:Connect(kill)

-- سحب لوحة التحكم
do
	local dragInput, dragStart, startPos
	header.InputBegan:Connect(function(i)
		if isPress(i) then
			dragInput, dragStart, startPos = i, i.Position, main.AbsolutePosition
		end
	end)
	track(UIS.InputChanged:Connect(function(i)
		if dragInput and ((dragInput.UserInputType == Enum.UserInputType.Touch and i == dragInput)
			or (dragInput.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement)) then
			local d = i.Position - dragStart
			main.Position = UDim2.fromOffset(startPos.X + d.X, startPos.Y + d.Y)
		end
	end))
	track(UIS.InputEnded:Connect(function(i)
		if i == dragInput then dragInput = nil end
	end))
end

-- كشف DraftDrawing / DrawingCodec بشكل معزول تماماً
pcall(function()
	for _, d in ipairs(RepStorage:GetDescendants()) do
		if d.Name == "DraftDrawing" and d:IsA("RemoteEvent") then draftEvent = d; break end
	end
	local function findPath(root, path)
		local cur = root
		for seg in string.gmatch(path, "[^%.]+") do cur = cur and cur:FindFirstChild(seg) end
		return cur
	end
	for _, p in ipairs({ "GameShared.DrawingCodec", "GalleryShared.DrawingCodec", "Shared.DrawingCodec" }) do
		local m = findPath(RepStorage, p)
		if m and m:IsA("ModuleScript") then
			codecMod = m
			local ok, res = pcall(require, m)
			if ok and type(res) == "table" then codecTbl = res; break end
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
		wrappedPack = (type(newcclosure) == "function") and newcclosure(wrap) or wrap
		local ok = pcall(function() codecTbl.Pack = wrappedPack end)
		packHooked = ok
		if not ok and type(hookfunction) == "function" then
			packHooked = pcall(function() hookfunction(oldPack, wrappedPack) end)
		end
	end
end)

log(string.format("v%s جاهز | draft=%s | codec=%s | hooked=%s",
	VERSION, tostring(draftEvent ~= nil), tostring(codecTbl ~= nil), tostring(packHooked)))
print(string.format("[DMP] v%s UI shown | draft=%s codec=%s hooked=%s",
	VERSION, tostring(draftEvent ~= nil), tostring(codecTbl ~= nil), tostring(packHooked)))
