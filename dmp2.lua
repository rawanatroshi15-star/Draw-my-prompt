-- DMP v14 — English UI (Roblox fonts have no Arabic glyphs)
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local AS = game:GetService("AssetService")
local cam = workspace.CurrentCamera
local plr = Players.LocalPlayer

local CFG = {
    thresh = 0.55,
    delay = 0.011,
    maxPts = 2600,
    mode = "Print",
    input = (UIS.TouchEnabled and not UIS.KeyboardEnabled) and "Touch" or "Mouse"
}

local vp = cam.ViewportSize
local rect = nil
local grayFull, srcW, srcH, gray, maskW, maskH
local running, stopReq = false, false

local hud
do
    local ok = pcall(function() hud = gethui() end)
    if (not ok) or (not hud) then hud = plr:WaitForChild("PlayerGui") end
end

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

-- ============ MENU ============
local gui = Instance.new("ScreenGui")
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 9999
gui.Parent = hud

local panel = mk("Frame", {
    Size = UDim2.fromOffset(310, 262),
    Position = UDim2.new(1, -320, 0, 8),
    BackgroundColor3 = Color3.fromRGB(22, 22, 30),
    BorderSizePixel = 1,
    BorderColor3 = Color3.fromRGB(70, 70, 100),
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 12) }, panel)

local bar = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 36),
    BackgroundColor3 = Color3.fromRGB(36, 36, 52),
    BorderSizePixel = 0,
    Active = true,
}, panel)
mk("UICorner", { CornerRadius = UDim.new(0, 12) }, bar)
mk("TextLabel", {
    Size = UDim2.fromOffset(230, 36),
    Position = UDim2.fromOffset(10, 0),
    BackgroundTransparency = 1,
    Text = "DMP v14",
    TextColor3 = Color3.fromRGB(120, 220, 255),
    Font = Enum.Font.GothamBold,
    TextSize = 16,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = bar,
})
local gearBtn = mk("TextButton", {
    Size = UDim2.fromOffset(30, 26),
    Position = UDim2.new(1, -64, 0, 5),
    BackgroundColor3 = Color3.fromRGB(70, 70, 95),
    Text = "=",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    Parent = bar,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, gearBtn)
local closeBtn = mk("TextButton", {
    Size = UDim2.fromOffset(30, 26),
    Position = UDim2.new(1, -34, 0, 5),
    BackgroundColor3 = Color3.fromRGB(150, 50, 50),
    Text = "X",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    Parent = bar,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, closeBtn)

local status = mk("TextLabel", {
    Size = UDim2.new(1, -16, 0, 24),
    Position = UDim2.fromOffset(8, 40),
    BackgroundColor3 = Color3.fromRGB(12, 12, 18),
    BorderSizePixel = 0,
    Text = "v14 ready - paste URL then Print",
    TextColor3 = Color3.fromRGB(160, 255, 160),
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Center,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)

local function say(t, c)
    status.Text = t
    status.TextColor3 = c or Color3.fromRGB(160, 255, 160)
end

local urlBox = mk("TextBox", {
    Size = UDim2.new(1, -58, 0, 34),
    Position = UDim2.fromOffset(8, 68),
    BackgroundColor3 = Color3.fromRGB(12, 12, 18),
    BorderSizePixel = 0,
    Text = "",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.Gotham,
    TextSize = 11,
    PlaceholderText = "Image URL from Google...",
    ClearTextOnFocus = false,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, urlBox)

local pasteBtn = mk("TextButton", {
    Size = UDim2.fromOffset(50, 34),
    Position = UDim2.new(1, -56, 0, 68),
    BackgroundColor3 = Color3.fromRGB(70, 90, 150),
    Text = "Paste",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, pasteBtn)

local printBtn = mk("TextButton", {
    Size = UDim2.new(1, -16, 0, 46),
    Position = UDim2.fromOffset(8, 106),
    BackgroundColor3 = Color3.fromRGB(30, 150, 70),
    Text = "PRINT IMAGE",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 18,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, printBtn)

local function rowBtn(t, x, y, w, col)
    local b = mk("TextButton", {
        Size = UDim2.fromOffset(w, 40),
        Position = UDim2.fromOffset(x, y),
        BackgroundColor3 = col,
        Text = t,
        TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        Parent = panel,
    })
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
    return b
end
local autoBtn = rowBtn("AUTO-DETECT", 8, 156, 147, Color3.fromRGB(40, 95, 130))
local manualBtn = rowBtn("MANUAL", 163, 156, 139, Color3.fromRGB(75, 65, 155))
local drawBtn = rowBtn("TEST DRAW", 8, 200, 147, Color3.fromRGB(160, 105, 40))
local stopBtn = rowBtn("STOP", 163, 200, 139, Color3.fromRGB(150, 45, 45))

local adv = mk("Frame", {
    Size = UDim2.new(1, -16, 0, 60),
    Position = UDim2.fromOffset(8, 246),
    BackgroundTransparency = 1,
    Visible = false,
    Parent = panel,
})
local modeBtn = mk("TextButton", {
    Size = UDim2.fromOffset(138, 30),
    Position = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Color3.fromRGB(85, 65, 140),
    Text = "Mode: Print",
    TextColor3 = Color3.new(1,1,1),
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, modeBtn)
local inBtn = mk("TextButton", {
    Size = UDim2.fromOffset(150, 30),
    Position = UDim2.fromOffset(140, 0),
    BackgroundColor3 = Color3.fromRGB(50, 50, 75),
    Text = "Input: " .. CFG.input,
    TextColor3 = Color3.new(1,1,1),
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, inBtn)
local thrVal = mk("TextLabel", {
    Size = UDim2.fromOffset(160, 28),
    Position = UDim2.fromOffset(0, 32),
    BackgroundTransparency = 1,
    Text = "Threshold: 0.55",
    TextColor3 = Color3.fromRGB(180, 180, 210),
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = adv,
})
local thrMinus = mk("TextButton", {
    Size = UDim2.fromOffset(44, 24), Position = UDim2.fromOffset(196, 32),
    BackgroundColor3 = Color3.fromRGB(60, 60, 85), Text = "-",
    TextColor3 = Color3.new(1,1,1), Font = Enum.Font.GothamBold, TextSize = 14, Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, thrMinus)
local thrPlus = mk("TextButton", {
    Size = UDim2.fromOffset(44, 24), Position = UDim2.fromOffset(244, 32),
    BackgroundColor3 = Color3.fromRGB(60, 60, 85), Text = "+",
    TextColor3 = Color3.new(1,1,1), Font = Enum.Font.GothamBold, TextSize = 14, Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, thrPlus)

-- drag panel
do
    local drag = false
    bar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            drag = true
        end
    end)
    bar.InputEnded:Connect(function() drag = false end)
    UIS.InputChanged:Connect(function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            panel.Position = UDim2.new(panel.Position.X.Scale, panel.Position.X.Offset + i.Delta.X,
                panel.Position.Y.Scale, panel.Position.Y.Offset + i.Delta.Y)
        end
    end)
end

closeBtn.MouseButton1Click:Connect(function() gui:Destroy() end)
gearBtn.MouseButton1Click:Connect(function()
    adv.Visible = not adv.Visible
    panel.Size = UDim2.fromOffset(310, adv.Visible and 320 or 262)
end)
pasteBtn.MouseButton1Click:Connect(function()
    local ok, t = pcall(function() return getclipboard() end)
    if ok and type(t) == "string" and t ~= "" then
        urlBox.Text = t:gsub("%s+$", "")
        say("URL pasted")
    else
        say("Clipboard empty", Color3.fromRGB(255, 170, 120))
    end
end)
modeBtn.MouseButton1Click:Connect(function()
    CFG.mode = (CFG.mode == "Print") and "Line" or "Print"
    modeBtn.Text = "Mode: " .. CFG.mode
end)
inBtn.MouseButton1Click:Connect(function()
    local o = { "Touch", "Mouse", "Exec" }
    local i = table.find(o, CFG.input) or 1
    CFG.input = o[(i % #o) + 1]
    inBtn.Text = "Input: " .. CFG.input
end)
thrMinus.MouseButton1Click:Connect(function()
    CFG.thresh = math.max(0.15, CFG.thresh - 0.05)
    thrVal.Text = ("Threshold: %.2f"):format(CFG.thresh)
end)
thrPlus.MouseButton1Click:Connect(function()
    CFG.thresh = math.min(0.9, CFG.thresh + 0.05)
    thrVal.Text = ("Threshold: %.2f"):format(CFG.thresh)
end)

-- ============ GREEN FRAME ============
local fxGui = Instance.new("ScreenGui")
fxGui.IgnoreGuiInset = true
fxGui.DisplayOrder = 9998
fxGui.Parent = hud
local fx = mk("Frame", {
    Size = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Color3.fromRGB(60, 255, 120),
    BackgroundTransparency = 0.92,
    BorderSizePixel = 0,
    Visible = false,
}, fxGui)
mk("UIStroke", { Color = Color3.fromRGB(60, 255, 120), Thickness = 2 }, fx)

local handles = {}
for _, s in ipairs({ {0,0}, {1,0}, {1,1}, {0,1} }) do
    local h = mk("Frame", {
        Size = UDim2.fromOffset(24, 24),
        BackgroundColor3 = Color3.fromRGB(60, 255, 120),
        BackgroundTransparency = 0.1,
        BorderSizePixel = 0,
        Visible = false,
    }, fxGui)
    mk("UICorner", { CornerRadius = UDim.new(1, 0) }, h)
    handles[#handles + 1] = { f = h, ax = s[1], ay = s[2] }
end

local function syncFx()
    if not rect then
        fx.Visible = false
        for _, h in ipairs(handles) do h.f.Visible = false end
        return
    end
    fx.Position = UDim2.fromOffset(rect.x, rect.y)
    fx.Size = UDim2.fromOffset(rect.w, rect.h)
    fx.Visible = true
    for _, h in ipairs(handles) do
        h.f.Visible = true
        h.f.Position = UDim2.fromOffset(rect.x + h.ax * rect.w - 12, rect.y + h.ay * rect.h - 12)
    end
end

local op = nil
local function cornerAt(px, py)
    if not rect then return nil end
    for _, h in ipairs(handles) do
        local cx = rect.x + h.ax * rect.w
        local cy = rect.y + h.ay * rect.h
        if (px - cx) ^ 2 + (py - cy) ^ 2 < 900 then return h end
    end
    return nil
end

UIS.InputBegan:Connect(function(i)
    if not rect then return end
    if i.UserInputType ~= Enum.UserInputType.MouseButton1 and i.UserInputType ~= Enum.UserInputType.Touch then return end
    local p = i.Position
    local h = cornerAt(p.X, p.Y)
    if h then
        op = { kind = "corner", fx = (h.ax == 0) and (rect.x + rect.w) or rect.x,
            fy = (h.ay == 0) and (rect.y + rect.h) or rect.y }
    elseif p.X >= rect.x and p.X <= rect.x + rect.w and p.Y >= rect.y and p.Y <= rect.y + rect.h then
        op = { kind = "move", sx = p.X, sy = p.Y, ax = rect.x, ay = rect.y }
    end
end)

UIS.InputChanged:Connect(function(i)
    if not op or not rect then return end
    if i.UserInputType ~= Enum.UserInputType.MouseMovement and i.UserInputType ~= Enum.UserInputType.Touch then return end
    local p = i.Position
    if op.kind == "move" then
        rect.x = math.clamp(op.ax + (p.X - op.sx), 10, vp.X - rect.w - 10)
        rect.y = math.clamp(op.ay + (p.Y - op.sy), 80, vp.Y - rect.h - 90)
    else
        local x1, x2 = math.min(op.fx, p.X), math.max(op.fx, p.X)
        local y1, y2 = math.min(op.fy, p.Y), math.max(op.fy, p.Y)
        rect.x, rect.y = x1, y1
        rect.w = math.max(80, x2 - x1)
        rect.h = math.max(80, y2 - y1)
    end
    syncFx()
end)

UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        op = nil
    end
end)

-- ============ AUTO ============
local function lightColor(c)
    local _, s, v = c:ToHSV()
    return s < 0.35 and v > 0.7
end
autoBtn.MouseButton1Click:Connect(function()
    say("Scanning...", Color3.fromRGB(150, 220, 255))
    local best, bestArea = nil, 0
    for _, o in ipairs(plr.PlayerGui:GetDescendants()) do
        if o:IsA("Frame") or o:IsA("ImageLabel") then
            local ap, as = o.AbsolutePosition, o.AbsoluteSize
            if ap and as and as.X >= 80 and as.Y >= 80 then
                if lightColor(o.BackgroundColor3) and o.BackgroundTransparency < 0.5 then
                    local a = as.X * as.Y
                    if a > bestArea then
                        bestArea, best = a, { x = ap.X, y = ap.Y, w = as.X, h = as.Y }
                    end
                end
            end
        end
    end
    if best then rect = best
    else rect = { x = math.max(10, math.floor(vp.X/2)-280), y = math.max(90, math.floor(vp.Y/2)-180), w = 560, h = 360 } end
    syncFx()
    say(("Frame %dx%d - drag it over the canvas"):format(math.floor(rect.w), math.floor(rect.h)), Color3.fromRGB(150, 220, 255))
end)

manualBtn.MouseButton1Click:Connect(function()
    rect = { x = math.max(10, math.floor(vp.X/2)-280), y = math.max(90, math.floor(vp.Y/2)-180), w = 560, h = 360 }
    syncFx()
    say("Drag the green frame over the canvas", Color3.fromRGB(150, 220, 255))
end)

-- ============ IMAGE LOADING ============
local function urlenc(s)
    return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end
local UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36"
local function fetchUrl(u)
    local rq = request or http_request or (syn and syn.request)
    if rq then
        local ok, r = pcall(function()
            return rq({ Url = u, Method = "GET", Headers = { ["User-Agent"] = UA, ["Accept"] = "image/*" } })
        end)
        if ok and r and r.StatusCode == 200 and r.Body and #r.Body > 64 then return r.Body end
    end
    local ok2, b = pcall(function() return game:HttpGet(u) end)
    if ok2 and type(b) == "string" and #b > 64 then return b end
    return nil
end
local function magic(d)
    if not d or #d < 40 then return nil end
    if d:sub(1, 4) == "\137PNG" then return "png" end
    if d:byte(1) == 0xFF and d:byte(2) == 0xD8 then return "jpg" end
    if d:sub(1, 4) == "GIF8" then return "gif" end
    return "png"
end

local function loadImg(src)
    src = (src or ""):gsub("%s+$", "")
    if src == "" then say("Paste an image URL first", Color3.fromRGB(255, 170, 120)) return end
    task.spawn(function()
        say("Loading image...", Color3.fromRGB(150, 220, 255))
        local d = fetchUrl(src)
        if not d then
            local e = urlenc(src)
            local proxies = {
                "https://wsrv.nl/?url=" .. e .. "&output=png&w=512",
                "https://images.weserv.nl/?url=" .. e .. "&output=png&w=512",
                "https://api.allorigins.win/raw?url=" .. e,
            }
            for i, u in ipairs(proxies) do
                say(("Proxy %d/3..."):format(i), Color3.fromRGB(150, 220, 255))
                d = fetchUrl(u)
                if d then break end
            end
        end
        if not d then
            say("Cant fetch - save image as dmp.png in Delta", Color3.fromRGB(255, 150, 150))
            return
        end
        local ext = magic(d)
        local wf = pcall(function() writefile("dmp_img." .. ext, d) end)
        if not wf then say("Write failed") return end
        local gca, cid = pcall(function() return getcustomasset("dmp_img." .. ext) end)
        if not gca then say("getcustomasset failed") return end
        local ei
        pcall(function()
            if AS.CreateEditableImageAsync and Content then
                ei = AS.CreateEditableImageAsync(Content.fromUri(cid))
            end
        end)
        if not ei then pcall(function() ei = AS.CreateEditableImage({ Image = cid }) end) end
        if not ei then say("Image create failed") return end
        task.wait(0.5)
        local sz = ei.Size
        local w, h = math.floor(sz.X), math.floor(sz.Y)
        if w < 8 or h < 8 then say("Image empty or rejected") return end
        local pix
        for _, name in ipairs({ "ReadPixels", "readPixels", "GetPixels" }) do
            local ok, res = pcall(function() return ei[name](ei, Vector2.new(0, 0), Vector2.new(w, h)) end)
            if ok and res ~= nil then
                local t = typeof(res)
                local len = (t == "buffer") and buffer.len(res) or (t == "string" and #res) or (t == "table" and #res) or 0
                if len >= w * h * 3 then pix = res; break end
            end
        end
        if not pix then say("Cant read pixels") return end
        local t = typeof(pix)
        local b0 = (t == "table" and pix[0] ~= nil) and 1 or 0
        local function at(o)
            if t == "buffer" then return buffer.readu8(pix, o) end
            if t == "string" then return pix:byte(o + 1) or 255 end
            return (pix[o + b0] or 255)
        end
        local probe = at(0)
        local sc = probe > 1.5 and (1 / 255) or 1
        srcW, srcH = w, h
        grayFull = table.create(w * h)
        for y = 0, h - 1 do
            for x = 0, w - 1 do
                local o = (y * w + x) * 4
                local r = at(o) * sc
                local g = at(o + 1) * sc
                local bl = at(o + 2) * sc
                grayFull[y * w + x + 1] = 0.299 * r + 0.587 * g + 0.114 * bl
            end
        end
        say(("Image ready %dx%d - press PRINT"):format(w, h))
    end)
end

-- ============ STROKES ============
local function buildStrokes()
    local strokes = {}
    if not grayFull or not rect then return strokes end
    local detail = math.clamp(math.floor(rect.w / 3), 32, 140)
    local step = math.max(1, math.floor(srcW / detail))
    maskW = math.max(2, math.floor(srcW / step))
    maskH = math.max(2, math.floor(srcH / step))
    gray = table.create(maskW * maskH, 1)
    for y = 0, maskH - 1 do
        local row = y * step * srcW
        for x = 0, maskW - 1 do
            gray[y * maskW + x + 1] = grayFull[row + x * step + 1]
        end
    end
    local total = maskW * maskH
    local solid = table.create(total, false)
    for i = 1, total do solid[i] = gray[i] < CFG.thresh end
    CFG.maxPts = math.clamp(math.floor(rect.w * rect.h / 250), 800, 6000)
    local sp = math.clamp(math.floor(math.sqrt(total / (2 * CFG.maxPts)) + 0.5), 1, 8)
    local sx = rect.w / (maskW - 1)
    local sy = rect.h / (maskH - 1)
    local n = 0
    local cur, lastX = nil, -99
    for ry = 0, maskH - 1, sp do
        local flip = (math.floor(ry / sp) % 2) == 1
        local from, to, st = 0, maskW - 1, 1
        if flip then from, to, st = maskW - 1, 0, -1 end
        local x = from
        while (st > 0 and x <= to) or (st < 0 and x >= to) do
            if solid[ry * maskW + x + 1] then
                if not cur or math.abs(x - lastX) > 6 then
                    cur = {}
                    strokes[#strokes + 1] = cur
                end
                cur[#cur + 1] = Vector2.new(rect.x + x * sx, rect.y + ry * sy)
                n = n + 1
                lastX = x
                if n >= CFG.maxPts then return strokes end
            else
                lastX = -99
            end
            x = x + st
        end
    end
    return strokes
end

-- ============ INPUT ============
local function send(kind, p)
    pcall(function()
        if CFG.input == "Touch" then
            local st = Enum.UserInputState.Begin
            if kind == "move" then st = Enum.UserInputState.Change elseif kind == "up" then st = Enum.UserInputState.End end
            VIM:SendTouchEvent(1, p, st)
        elseif CFG.input == "Exec" then
            mousemoveabs(p.X, p.Y)
            if kind == "down" then mouse1press() elseif kind == "up" then mouse1release() end
        else
            VIM:SendMouseMove(p.X, p.Y)
            if kind ~= "move" then
                VIM:SendMouseButtonEvent(p.X, p.Y, 0, kind == "down", game, 1)
            end
        end
    end)
end

-- ============ TEST DRAW ============
drawBtn.MouseButton1Click:Connect(function()
    if running then return end
    if not rect then rect = { x = math.max(10, math.floor(vp.X/2)-200), y = math.max(90, math.floor(vp.Y/2)-150), w = 400, h = 300 }; syncFx() end
    say("Drawing test line...", Color3.fromRGB(150, 220, 255))
    running = true
    gui.Enabled = false
    task.spawn(function()
        local p = Vector2.new(rect.x + rect.w / 2, rect.y + rect.h / 2)
        send("down", p)
        for i = 1, 10 do
            task.wait(0.03)
            send("move", p + Vector2.new(i * 8, 0))
        end
        send("up", p + Vector2.new(80, 0))
        task.wait(0.1)
        gui.Enabled = true
        running = false
        say("Black line appeared? input OK")
    end)
end)

-- ============ PRINT ============
printBtn.MouseButton1Click:Connect(function()
    if running then return end
    if not grayFull then
        loadImg(urlBox.Text)
        return
    end
    if not rect then
        rect = { x = math.max(10, math.floor(vp.X/2)-280), y = math.max(90, math.floor(vp.Y/2)-180), w = 560, h = 360 }
        syncFx()
        say("Adjust frame then press PRINT again", Color3.fromRGB(255, 190, 120))
        return
    end
    local strokes = buildStrokes()
    if #strokes < 3 then
        say("Image empty - lower threshold", Color3.fromRGB(255, 170, 120))
        return
    end
    running = true
    stopReq = false
    gui.Enabled = false
    fxGui.Enabled = false
    task.spawn(function()
        for _, s in ipairs(strokes) do
            if stopReq then break end
            if #s > 0 then
                send("down", s[1])
                task.wait(CFG.delay * 1.5)
                for i = 2, #s do
                    if stopReq then break end
                    send("move", s[i])
                    task.wait(CFG.delay)
                end
                send("up", s[#s])
                task.wait(CFG.delay)
            end
        end
        running = false
        gui.Enabled = true
        fxGui.Enabled = true
        say(stopReq and "Stopped" or "Done drawing")
    end)
end)

stopBtn.MouseButton1Click:Connect(function() stopReq = true end)

print("DMP v14 loaded")
