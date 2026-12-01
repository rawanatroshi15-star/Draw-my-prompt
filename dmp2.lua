--============================================================--
--  DRAW MY PROMPT  v15  (clean build, English UI)
--============================================================--

local function showError(msg)
    warn("[DMP v15 ERROR]", msg)
    pcall(function()
        local p = game:GetService("Players").LocalPlayer
        local g = p and p:FindFirstChild("PlayerGui")
        if not g then return end
        local s = Instance.new("ScreenGui")
        s.DisplayOrder = 999999
        s.Parent = g
        local f = Instance.new("Frame")
        f.Size = UDim2.new(1, 0, 0, 90)
        f.Position = UDim2.new(0, 0, 0, 0)
        f.BackgroundColor3 = Color3.new(0.65, 0, 0)
        f.Parent = s
        local l = Instance.new("TextLabel")
        l.Size = UDim2.new(1, -20, 1, -10)
        l.Position = UDim2.new(0, 10, 0, 5)
        l.BackgroundTransparency = 1
        l.TextColor3 = Color3.new(1, 1, 1)
        l.Font = Enum.Font.Gotham
        l.TextSize = 13
        l.TextWrapped = true
        l.Text = "DMP v15 ERROR:\n" .. tostring(msg)
        l.Parent = f
    end)
end

local ok, err = pcall(function()

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local VIM = game:GetService("VirtualInputManager")
local AS = game:GetService("AssetService")
local cam = workspace.CurrentCamera
local plr = Players.LocalPlayer

local CFG = { thresh = 0.55, delay = 0.011, input = "Mouse", mode = "Print" }

local vp = cam.ViewportSize
local rect
local grayFull, srcW, srcH
local running, stopReq = false, false

local hud = plr:WaitForChild("PlayerGui")
pcall(function()
    local h = gethui()
    if h and h ~= nil then hud = h end
end)

local function mk(cls, props, parent)
    local o = Instance.new(cls)
    for k, v in pairs(props or {}) do o[k] = v end
    o.Parent = parent
    return o
end

--===== MENU =====
local gui = mk("ScreenGui", { ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 999 }, hud)

local panel = mk("Frame", {
    Size = UDim2.fromOffset(300, 244),
    Position = UDim2.new(1, -312, 0, 10),
    BackgroundColor3 = Color3.fromRGB(20, 21, 30),
    BorderSizePixel = 0,
    Active = true,
}, gui)
mk("UICorner", { CornerRadius = UDim.new(0, 12) }, panel)
mk("UIStroke", { Color = Color3.fromRGB(60, 120, 255), Thickness = 1 }, panel)

local titleBar = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 36),
    BackgroundColor3 = Color3.fromRGB(32, 34, 50),
    BorderSizePixel = 0,
    Active = true,
}, panel)
mk("UICorner", { CornerRadius = UDim.new(0, 12) }, titleBar)

mk("TextLabel", {
    Size = UDim2.new(1, -120, 1, 0),
    Position = UDim2.new(0, 12, 0, 0),
    BackgroundTransparency = 1,
    Text = "DRAW MY PROMPT",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = titleBar,
})

mk("TextLabel", {
    Size = UDim2.fromOffset(40, 36),
    Position = UDim2.new(1, -150, 0, 0),
    BackgroundTransparency = 1,
    Text = "v15",
    TextColor3 = Color3.fromRGB(120, 220, 255),
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Parent = titleBar,
})

local gear = mk("TextButton", {
    Size = UDim2.fromOffset(30, 26),
    Position = UDim2.new(1, -64, 0, 5),
    BackgroundColor3 = Color3.fromRGB(66, 68, 90),
    Text = "=",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    Parent = titleBar,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, gear)

local closeBtn = mk("TextButton", {
    Size = UDim2.fromOffset(30, 26),
    Position = UDim2.new(1, -34, 0, 5),
    BackgroundColor3 = Color3.fromRGB(150, 50, 50),
    Text = "X",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    Parent = titleBar,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, closeBtn)

local status = mk("TextLabel", {
    Size = UDim2.new(1, -16, 0, 24),
    Position = UDim2.fromOffset(8, 40),
    BackgroundColor3 = Color3.fromRGB(12, 13, 18),
    BorderSizePixel = 0,
    Text = "Ready - paste URL then PRINT",
    TextColor3 = Color3.fromRGB(150, 255, 150),
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Center,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, status)

local function say(t, c)
    status.Text = t
    status.TextColor3 = c or Color3.fromRGB(150, 255, 150)
end

local url = mk("TextBox", {
    Size = UDim2.new(1, -62, 0, 32),
    Position = UDim2.fromOffset(8, 68),
    BackgroundColor3 = Color3.fromRGB(12, 13, 18),
    BorderSizePixel = 0,
    Text = "",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.Gotham,
    TextSize = 11,
    PlaceholderText = "Image URL...",
    ClearTextOnFocus = false,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, url)

local paste = mk("TextButton", {
    Size = UDim2.fromOffset(54, 32),
    Position = UDim2.new(1, -62, 0, 68),
    BackgroundColor3 = Color3.fromRGB(70, 90, 150),
    Text = "PASTE",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 11,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, paste)

local printBtn = mk("TextButton", {
    Size = UDim2.new(1, -16, 0, 44),
    Position = UDim2.fromOffset(8, 104),
    BackgroundColor3 = Color3.fromRGB(28, 150, 70),
    Text = "PRINT IMAGE",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 18,
    Parent = panel,
})
mk("UICorner", { CornerRadius = UDim.new(0, 10) }, printBtn)

local function rowBtn(t, x, y, w, col)
    local b = mk("TextButton", {
        Size = UDim2.fromOffset(w, 38),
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

local autoBtn   = rowBtn("AUTO", 8, 152, 140, Color3.fromRGB(40, 95, 130))
local manualBtn = rowBtn("MANUAL", 152, 152, 140, Color3.fromRGB(75, 65, 155))
local testBtn   = rowBtn("TEST DRAW", 8, 194, 140, Color3.fromRGB(160, 105, 40))
local stopBtn   = rowBtn("STOP", 152, 194, 140, Color3.fromRGB(150, 45, 45))

local adv = mk("Frame", {
    Size = UDim2.new(1, -16, 0, 56),
    Position = UDim2.fromOffset(8, 236),
    BackgroundTransparency = 1,
    Visible = false,
    Parent = panel,
})

local modeBtn = mk("TextButton", {
    Size = UDim2.fromOffset(138, 28), Position = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Color3.fromRGB(85, 65, 140), Text = "Mode: Print",
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 12,
    Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, modeBtn)

local inBtn = mk("TextButton", {
    Size = UDim2.fromOffset(140, 28), Position = UDim2.fromOffset(144, 0),
    BackgroundColor3 = Color3.fromRGB(50, 50, 75), Text = "Input: Mouse",
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 12,
    Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, inBtn)

local thrVal = mk("TextLabel", {
    Size = UDim2.fromOffset(150, 26), Position = UDim2.fromOffset(0, 30),
    BackgroundTransparency = 1, Text = "Threshold: 0.55",
    TextColor3 = Color3.fromRGB(180, 180, 210), Font = Enum.Font.Gotham, TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left, Parent = adv,
})

local thrM = mk("TextButton", {
    Size = UDim2.fromOffset(40, 22), Position = UDim2.fromOffset(180, 32),
    BackgroundColor3 = Color3.fromRGB(60, 60, 85), Text = "-",
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 14,
    Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, thrM)

local thrP = mk("TextButton", {
    Size = UDim2.fromOffset(40, 22), Position = UDim2.fromOffset(224, 32),
    BackgroundColor3 = Color3.fromRGB(60, 60, 85), Text = "+",
    TextColor3 = Color3.new(1, 1, 1), Font = Enum.Font.GothamBold, TextSize = 14,
    Parent = adv,
})
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, thrP)

-- drag menu
do
    local drag = false
    titleBar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            drag = true
        end
    end)
    titleBar.InputEnded:Connect(function()
        drag = false
    end)
    UIS.InputChanged:Connect(function(i)
        if drag and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            panel.Position = UDim2.new(panel.Position.X.Scale, panel.Position.X.Offset + i.Delta.X,
                panel.Position.Y.Scale, panel.Position.Y.Offset + i.Delta.Y)
        end
    end)
end

closeBtn.MouseButton1Click:Connect(function()
    gui:Destroy()
    if frameGui then frameGui:Destroy() end
end)

gear.MouseButton1Click:Connect(function()
    adv.Visible = not adv.Visible
    panel.Size = UDim2.fromOffset(300, adv.Visible and 300 or 244)
end)

paste.MouseButton1Click:Connect(function()
    local o, t = pcall(function() return getclipboard() end)
    if o and type(t) == "string" and t ~= "" then
        url.Text = t:gsub("%s+$", "")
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
    local o = { "Mouse", "Touch", "Exec" }
    local i = table.find(o, CFG.input) or 1
    CFG.input = o[i % #o + 1]
    inBtn.Text = "Input: " .. CFG.input
end)

thrM.MouseButton1Click:Connect(function()
    CFG.thresh = math.max(0.15, CFG.thresh - 0.05)
    thrVal.Text = ("Threshold: %.2f"):format(CFG.thresh)
end)

thrP.MouseButton1Click:Connect(function()
    CFG.thresh = math.min(0.9, CFG.thresh + 0.05)
    thrVal.Text = ("Threshold: %.2f"):format(CFG.thresh)
end)

--===== GREEN FRAME =====
local frameGui = mk("ScreenGui", { IgnoreGuiInset = true, DisplayOrder = 998 }, hud)

local fx = mk("Frame", {
    Size = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Color3.fromRGB(60, 255, 120),
    BackgroundTransparency = 0.92,
    BorderSizePixel = 0,
    Visible = false,
}, frameGui)
mk("UIStroke", { Color = Color3.fromRGB(60, 255, 120), Thickness = 2 }, fx)

local handles = {}
for _, s in ipairs({ {0, 0}, {1, 0}, {1, 1}, {0, 1} }) do
    local h = mk("Frame", {
        Size = UDim2.fromOffset(24, 24),
        BackgroundColor3 = Color3.fromRGB(60, 255, 120),
        BackgroundTransparency = 0.15,
        BorderSizePixel = 0,
        Visible = false,
    }, frameGui)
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
        rect.x = math.min(op.fx, p.X)
        rect.w = math.max(80, math.max(op.fx, p.X) - rect.x)
        rect.y = math.min(op.fy, p.Y)
        rect.h = math.max(80, math.max(op.fy, p.Y) - rect.y)
    end
    syncFx()
end)

UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
        op = nil
    end
end)

--===== AUTO / MANUAL =====
local function light(c)
    local _, s, v = c:ToHSV()
    return s < 0.35 and v > 0.7
end

local function defaultRect()
    return {
        x = math.max(10, math.floor(vp.X / 2) - 280),
        y = math.max(90, math.floor(vp.Y / 2) - 180),
        w = 560, h = 360,
    }
end

autoBtn.MouseButton1Click:Connect(function()
    say("Scanning...", Color3.fromRGB(150, 220, 255))
    local best, bestArea = nil, 0
    for _, o in ipairs(plr.PlayerGui:GetDescendants()) do
        if o:IsA("Frame") or o:IsA("ImageLabel") then
            local ap, as = o.AbsolutePosition, o.AbsoluteSize
            if ap and as and as.X >= 80 and as.Y >= 80 then
                if light(o.BackgroundColor3) and o.BackgroundTransparency < 0.5 then
                    local a = as.X * as.Y
                    if a > bestArea then
                        bestArea, best = a, { x = ap.X, y = ap.Y, w = as.X, h = as.Y }
                    end
                end
            end
        end
    end
    rect = best or defaultRect()
    syncFx()
    say(("Frame %dx%d - drag it over the canvas"):format(math.floor(rect.w), math.floor(rect.h)), Color3.fromRGB(150, 220, 255))
end)

manualBtn.MouseButton1Click:Connect(function()
    rect = defaultRect()
    syncFx()
    say("Drag the green frame over the canvas", Color3.fromRGB(150, 220, 255))
end)

--===== IMAGE =====
local function urlenc(s)
    return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36"

local function fetch(u)
    local rq = request or http_request or (syn and syn.request)
    if rq then
        local o, r = pcall(function()
            return rq({ Url = u, Method = "GET", Headers = { ["User-Agent"] = UA, ["Accept"] = "image/*" } })
        end)
        if o and r and r.StatusCode == 200 and r.Body and #r.Body > 64 then return r.Body end
    end
    local o2, b = pcall(function() return game:HttpGet(u) end)
    if o2 and type(b) == "string" and #b > 64 then return b end
end

local function kind(d)
    if not d or #d < 40 then return "png" end
    if d:sub(1, 4) == "\137PNG" then return "png" end
    if d:byte(1) == 0xFF and d:byte(2) == 0xD8 then return "jpg" end
    if d:sub(1, 4) == "GIF8" then return "gif" end
    return "png"
end

local function loadImage(src)
    src = (src or ""):gsub("%s+$", "")
    if src == "" then
        say("Paste an image URL first", Color3.fromRGB(255, 170, 120))
        return
    end
    task.spawn(function()
        say("Downloading...", Color3.fromRGB(150, 220, 255))
        local d = fetch(src)
        if not d then
            local e = urlenc(src)
            local proxies = {
                "https://wsrv.nl/?url=" .. e .. "&output=png&w=512",
                "https://images.weserv.nl/?url=" .. e .. "&output=png&w=512",
                "https://api.allorigins.win/raw?url=" .. e,
            }
            for i, u in ipairs(proxies) do
                say("Proxy " .. i .. "/3", Color3.fromRGB(150, 220, 255))
                d = fetch(u)
                if d then break end
            end
        end
        if not d then
            say("Download failed - save image as dmp.png in Delta", Color3.fromRGB(255, 150, 150))
            return
        end

        local name = "dmp_img." .. kind(d)
        local wf = pcall(function() writefile(name, d) end)
        if not wf then say("writefile failed") return end
        local gca, cid = pcall(function() return getcustomasset(name) end)
        if not gca then say("getcustomasset failed") return end

        local ei
        pcall(function()
            if AS.CreateEditableImageAsync and Content then
                ei = AS.CreateEditableImageAsync(Content.fromUri(cid))
            end
        end)
        if not ei then
            pcall(function() ei = AS.CreateEditableImage({ Image = cid }) end)
        end
        if not ei then say("CreateEditableImage failed") return end
        task.wait(0.6)

        local w, h = math.floor(ei.Size.X), math.floor(ei.Size.Y)
        if w < 8 or h < 8 then say("Image empty") return end

        local pix, pt
        for _, m in ipairs({ "ReadPixels", "readPixels", "GetPixels" }) do
            local o, res = pcall(function() return ei[m](ei, Vector2.new(0, 0), Vector2.new(w, h)) end)
            if o and res ~= nil then
                local t = typeof(res)
                local len = (t == "buffer") and buffer.len(res) or (t == "string" and #res) or (t == "table" and #res) or 0
                if len >= w * h * 3 then
                    pix, pt = res, t
                    break
                end
            end
        end
        if not pix then say("ReadPixels failed") return end

        local b0 = (pt == "table" and pix[0] ~= nil) and 1 or 0
        local function at(o)
            if pt == "buffer" then return buffer.readu8(pix, o) end
            if pt == "string" then return pix:byte(o + 1) or 255 end
            return pix[o + b0] or 255
        end
        local sc = (at(0) > 1.5) and (1 / 255) or 1
        srcW, srcH = w, h
        grayFull = table.create(w * h)
        for y = 0, h - 1 do
            for x = 0, w - 1 do
                local o = (y * w + x) * 4
                grayFull[y * w + x + 1] = (0.299 * at(o) + 0.587 * at(o + 1) + 0.114 * at(o + 2)) * sc
            end
        end
        say(("Image ready %dx%d - press PRINT"):format(w, h))
    end)
end

--===== STROKES =====
local function buildStrokes()
    local strokes = {}
    if not grayFull or not rect then return strokes end
    local detail = math.clamp(math.floor(rect.w / 3), 32, 140)
    local step = math.max(1, math.floor(srcW / detail))
    local mw = math.max(2, math.floor(srcW / step))
    local mh = math.max(2, math.floor(srcH / step))
    local msk = table.create(mw * mh, 1)
    for y = 0, mh - 1 do
        local row = y * step * srcW
        for x = 0, mw - 1 do
            msk[y * mw + x + 1] = grayFull[row + x * step + 1]
        end
    end
    local total = mw * mh
    local solid = table.create(total, false)
    for i = 1, total do solid[i] = msk[i] < CFG.thresh end

    local maxPts = math.clamp(math.floor(rect.w * rect.h / 250), 800, 6000)
    local sp = math.clamp(math.floor(math.sqrt(total / (2 * maxPts)) + 0.5), 1, 8)
    local sx, sy = rect.w / (mw - 1), rect.h / (mh - 1)
    local n = 0
    local cur, lastX = nil, -99
    for ry = 0, mh - 1, sp do
        local flip = (math.floor(ry / sp) % 2) == 1
        local from, to, st = 0, mw - 1, 1
        if flip then from, to, st = mw - 1, 0, -1 end
        local x = from
        while (st > 0 and x <= to) or (st < 0 and x >= to) do
            if solid[ry * mw + x + 1] then
                if not cur or math.abs(x - lastX) > 6 then
                    cur = {}
                    strokes[#strokes + 1] = cur
                end
                cur[#cur + 1] = Vector2.new(rect.x + x * sx, rect.y + ry * sy)
                n = n + 1
                lastX = x
                if n >= maxPts then return strokes end
            else
                lastX = -99
            end
            x = x + st
        end
    end
    return strokes
end

--===== INPUT =====
local simMouseMove = {
    function(p) VIM:SendMouseMoveEvent(p.X, p.Y) end,
    function(p) VIM:SendMouseMoveEvent(p) end,
}

local function send(kind, p)
    local px, py = p.X, p.Y
    if CFG.input == "Exec" then
        return pcall(function()
            if kind == "down" then
                if mousemoveabs then mousemoveabs(px, py) end
                if mouse1press then mouse1press() end
            elseif kind == "move" then
                if mousemoveabs then mousemoveabs(px, py) end
            elseif kind == "up" then
                if mouse1release then mouse1release() end
            end
        end)
    elseif CFG.input == "Touch" then
        local st = Enum.UserInputState.Begin
        if kind == "move" then st = Enum.UserInputState.Change elseif kind == "up" then st = Enum.UserInputState.End end
        return pcall(function() VIM:SendTouchEvent(1, p, st) end)
    end
    if kind ~= "move" then
        return pcall(function() VIM:SendMouseButtonEvent(px, py, 0, kind == "down", game, 0) end)
    end
    for _, f in ipairs(simMouseMove) do
        if pcall(f, p) then return true end
    end
    return false
end

--===== TEST DRAW (square) =====
testBtn.MouseButton1Click:Connect(function()
    if running then return end
    if not rect then rect = defaultRect(); syncFx() end
    say("Drawing test square...", Color3.fromRGB(150, 220, 255))
    running = true
    gui.Enabled = false
    task.spawn(function()
        local x0 = rect.x + rect.w / 2 - 40
        local y0 = rect.y + rect.h / 2 - 40
        local s = 80
        local pts = {}
        for i = 0, s do pts[#pts + 1] = Vector2.new(x0 + i, y0) end
        for i = 0, s do pts[#pts + 1] = Vector2.new(x0 + s, y0 + i) end
        for i = 0, s do pts[#pts + 1] = Vector2.new(x0 + s - i, y0 + s) end
        for i = 0, s do pts[#pts + 1] = Vector2.new(x0, y0 + s - i) end
        send("down", pts[1])
        for i = 2, #pts do
            if stopReq then break end
            send("move", pts[i])
            task.wait(0.005)
        end
        send("up", pts[#pts])
        task.wait(0.1)
        gui.Enabled = true
        running = false
        say("Square drawn? input OK", Color3.fromRGB(150, 255, 150))
    end)
end)

--===== PRINT =====
printBtn.MouseButton1Click:Connect(function()
    if running then return end
    if not grayFull then
        loadImage(url.Text)
        return
    end
    if not rect then
        rect = defaultRect()
        syncFx()
        say("Adjust frame then press PRINT", Color3.fromRGB(255, 190, 120))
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
    frameGui.Enabled = false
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
        frameGui.Enabled = true
        say(stopReq and "Stopped" or "Done", Color3.fromRGB(150, 255, 150))
    end)
end)

stopBtn.MouseButton1Click:Connect(function()
    stopReq = true
end)

say("Ready - v15")
print("DMP v15 loaded")

end)

if not ok then
    showError(err)
end
