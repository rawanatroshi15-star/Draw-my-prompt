--[[=========================================================
  DMP v5.7  |  Draw My Prompt - Image To Canvas
  v5.7 fixes the "all dots" look:
   * ROOT CAUSE: every cell was drawn as a small round dot whose real width
     was only ~65% of the cell (the stroke 'widths' were copied from a short
     stroke of yours), so white gaps showed between the dots.
     Now strokes use full width (255), are sized to COVER the whole cell and
     run edge-to-edge with a small overlap -> solid, gap-free picture.
   * NEW "Brush" button (x1.0 / x1.25 / x1.5 / x2.0) = thickness vs cell size.
       still dots/gaps -> raise it,   blurry -> lower it.
   * NEW "PRINT" button = printer mode: picks the FINEST grid the game
     allows (auto detail) and prints top to bottom with a % progress.
   * "DRAW" = same engine, but uses your Detail number.
   * "DATA" = the old PRINT DATA report (console + clipboard), draws nothing.
   * Detail: type 0 (or auto / max) = finest grid that fits. Default is 90.
   * Note: the game stores drawings as strokes and caps them
     (MaxCommands = 6000), so a real pixel-by-pixel print is impossible;
     PRINT gets as close as that cap allows.
  Everything else (Quality, Area, instance capture, Append API...) is v5.6.
  v5.8 NEW "HUMAN" button: draws like a person, not a printer.
   * area by area, random sweep direction (down / up / left->right / right->left),
     zig-zag stroke direction, slightly wobbly strokes with varying pressure/size
   * uneven rhythm (bursts + short pauses) spread over the TOTAL time you pick
     (Time button: click -> done, image prep included). STOP cancels at any moment.
   * Cap button = max strokes (lower = calmer, longer brush strokes)
=========================================================]]

local VERSION = "5.8"
local MAXDETAIL = 240
local new = Instance.new
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local LP = Players.LocalPlayer

local _sid = setthreadidentity or setidentity or (syn and syn.set_thread_identity)
local function elevate() if _sid then pcall(_sid, 8) end end
elevate()

local logLbl -- assigned in the UI section
local function log(m)
	m = tostring(m)
	print("[DMP] " .. m)
	if logLbl then
		pcall(function() logLbl.Text = string.sub(m, 1, 330) end)
	end
end

local function spawnSafe(fn)
	task.spawn(function()
		elevate()
		local ok, err = xpcall(fn, function(e) return tostring(e) .. "\n" .. debug.traceback() end)
		if not ok then
			print("[DMP] ERROR: " .. tostring(err))
			log("Error: " .. (tostring(err):match("^[^\n]*") or "?"))
		end
	end)
end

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

local function listFns(t)
	local names, seen = {}, {}
	local function add(tbl)
		if type(tbl) ~= "table" then return end
		for k, v in pairs(tbl) do
			if type(k) == "string" and type(v) == "function" and not seen[k] then
				seen[k] = true
				names[#names + 1] = k
			end
		end
	end
	add(t)
	local ok, mt = pcall(getmetatable, t)
	if ok and type(mt) == "table" then
		add(mt)
		if type(mt.__index) == "table" then add(mt.__index) end
	end
	table.sort(names)
	return names
end

local CANVAS = { w = 720, h = 516 }
if codec then
	if type(codec.Width) == "number" then CANVAS.w = codec.Width end
	if type(codec.Height) == "number" then CANVAS.h = codec.Height end
end

local blankBase
if codec and codec.Blank then
	local ok, b = pcall(codec.Blank)
	if not (ok and type(b) == "table") then ok, b = pcall(codec.Blank, codec) end
	if ok and type(b) == "table" then
		blankBase = b
		CANVAS.w = tonumber(b.width) or CANVAS.w
		CANVAS.h = tonumber(b.height) or CANVAS.h
	end
end

local live, liveArgs, liveArgN, livePrio = nil, nil, nil, 0
local inst = nil                 -- the REAL controller instance (owns Data / OpStack / ...)
local originals = {}             -- original (unhooked) controller functions, for PROBE
local renderFn, renderFnName
local learned = { tag = "draft", n = 2 }

local function newDrawing(cmds)
	local d = {}
	if blankBase then
		for k, v in pairs(blankBase) do
			if k ~= "commands" and k ~= "px" then d[k] = v end
		end
	end
	d.v = (blankBase and blankBase.v) or (live and live.v) or 1
	d.width, d.height = CANVAS.w, CANVAS.h
	d.commands = cmds
	return d
end

--=========================================================
-- 2) LIVE CAPTURE + INSTANCE + PACKER LEARNING
--=========================================================
local function noteCanvas(d)
	if type(d) == "table" then
		if type(d.width) == "number" then CANVAS.w = d.width end
		if type(d.height) == "number" then CANVAS.h = d.height end
	end
end

local function isDrawing(v)
	return type(v) == "table" and type(rawget(v, "commands")) == "table"
end

local function grab(d, prio, args, n)
	if not isDrawing(d) then return end
	if prio < livePrio then return end
	live, livePrio = d, prio
	if args then liveArgs, liveArgN = args, n end
	noteCanvas(d)
end

local ctrl -- assigned below

-- a table that owns a drawing in .Data is the controller instance
local function noteInstance(t)
	if inst or type(t) ~= "table" or t == ctrl or isDrawing(t) then return end
	local ok, d = pcall(function() return t.Data end)
	if ok and isDrawing(d) then
		inst = t
		grab(d, 3, nil, 0)
		print("[DMP] controller instance captured")
	end
end

local function hookField(tbl, key, factory)
	local orig = tbl[key]
	if type(orig) ~= "function" then return false end
	local real = orig
	if clonefunction then
		local okc, cl = pcall(clonefunction, orig)
		if okc and type(cl) == "function" then real = cl end
	end
	originals[key] = real
	local wrapped = factory(real)
	if hookfunction and pcall(hookfunction, orig, wrapped) then return true end
	return (pcall(function() tbl[key] = wrapped end))
end

local function findController()
	local ok, list = pcall(function() return LP:WaitForChild("PlayerScripts"):GetDescendants() end)
	if not ok then return nil end
	for _, d in ipairs(list) do
		if d:IsA("ModuleScript") and d.Name:lower():find("draw") and d.Name:lower():find("control") then
			local ok2, m = pcall(require, d)
			if ok2 and type(m) == "table" then return m end
		end
	end
	return nil
end

local sniffed = 0
local function sniff(root, depth)
	if type(root) ~= "table" then return end
	for _, v in pairs(root) do
		if isDrawing(v) then grab(v, 2) return end
		sniffed = sniffed + 1
		if sniffed > 3000 then return end
	end
	if (depth or 0) < 2 then
		for _, v in pairs(root) do
			if type(v) == "table" and v ~= root then sniff(v, (depth or 0) + 1) end
		end
	end
end

-- runs inside pcall on every hooked call (never breaks the game)
local function capture(k, real, ...)
	local n = select("#", ...)
	if n == 0 then return end
	if not inst then noteInstance((...)) end
	for i = 1, math.min(n, 4) do
		local v = select(i, ...)
		if isDrawing(v) then
			grab(v, 3, table.pack(...), n)
			renderFn, renderFnName = real, k
			return
		end
	end
end

local hookedCtrl = {}
local function hookController(c)
	if not c then return 0 end
	local hits = 0
	for k, v in pairs(c) do
		if type(k) == "string" and type(v) == "function" and not hookedCtrl[k]
			and k:sub(1, 1) ~= "_" then
			local lk = k:lower()
			if lk:find("render") or lk:find("draw") or lk:find("paint")
				or lk:find("redraw") or lk:find("refresh") then
				if hookField(c, k, function(real)
					return function(...)
						pcall(capture, k, real, ...)
						return real(...)
					end
				end) then
					hits = hits + 1
					hookedCtrl[k] = true
				end
			end
		end
	end
	return hits
end

-- fallback: find the instance by scanning memory (needs getgc)
local function findInstanceGC()
	if inst then return inst end
	if type(getgc) ~= "function" then return nil end
	local ok, list = pcall(getgc, true)
	if not ok or type(list) ~= "table" then return nil end
	local pick
	for i = 1, #list do
		local t = list[i]
		if type(t) == "table" and t ~= ctrl then
			local d = rawget(t, "Data")
			if isDrawing(d) and (rawget(t, "OpStack") ~= nil or rawget(t, "RedoStack") ~= nil) then
				pick = t
				if live == nil or d == live then break end
			end
		end
		if i % 5000 == 0 then task.wait() end
	end
	if pick then
		inst = pick
		grab(rawget(pick, "Data"), 3, nil, 0)
		print("[DMP] controller instance found via getgc")
	end
	return inst
end

-- learn the packer by watching the game call its own codec
local packer = { fn = nil, name = nil, self = false, extra = {} }
local hookedCodec = {}
local function hookCodec()
	if not codec then return end
	for _, k in ipairs(listFns(codec)) do
		local lk = k:lower()
		if not hookedCodec[k] and not lk:find("unpack") and not lk:find("decode")
			and not lk:find("blank") and not lk:find("valid") then
			if hookField(codec, k, function(real)
				return function(...)
					local a = table.pack(...)
					local r = table.pack(real(...))
					pcall(function()
						if typeof(r[1]) == "buffer" then
							local si = (a[1] == codec) and 2 or 1
							if isDrawing(a[si]) then
								local extra = {}
								for i = si + 1, a.n do extra[#extra + 1] = a[i] end
								packer.fn, packer.name = real, k
								packer.self, packer.extra = (si == 2), extra
							end
						end
					end)
					return table.unpack(r, 1, r.n)
				end
			end) then hookedCodec[k] = true end
		end
	end
end

ctrl = findController()
if ctrl then
	sniff(ctrl, 0)
	hookController(ctrl)
end
hookCodec()

if draft then
	draft.OnClientEvent:Connect(function(...)
		local a = table.pack(...)
		if type(a[1]) == "string" then learned.tag = a[1] end
		if type(a[2]) == "number" then learned.n = a[2] end
		local buf = a[3]
		if typeof(buf) == "buffer" and codec and codec.Unpack then
			local ok, d = pcall(codec.Unpack, buf)
			if ok then grab(d, 1) end
		end
	end)
end

-- the drawing the game really edits (inst.Data when known)
local function target()
	if inst then
		local ok, d = pcall(function() return inst.Data end)
		if ok and isDrawing(d) then return d end
	end
	return live
end

--=========================================================
-- 3) STROKES (copy the format of YOUR real stroke)
--=========================================================
local FALLBACK = {
	layer = 1, erase = false, color = { 0, 0, 0 }, opacity = 1,
	size = 4, length = 1, points = { 0, 0, 1, 0 }, widths = { 115, 115 },
}

local ours = setmetatable({}, { __mode = "k" })
local rng = Random.new()
local tplCache = nil

local function copyShallow(t)
	local c = {}
	for k, v in pairs(t) do
		if type(v) == "table" then
			local cc = {}
			for a, b in pairs(v) do cc[a] = b end
			c[k] = cc
		else
			c[k] = v
		end
	end
	return c
end

local tplScore = 0
local function scoreCmd(c)
	if type(c) ~= "table" or ours[c] then return -1 end
	local s = 1
	if type(c.widths) == "table" and #c.widths > 0 then s = s + 100 end
	if type(c.length) == "number" then s = s + 50 end
	if type(c.points) == "table" then s = s + math.min(#c.points, 40) end
	return s
end

-- best real stroke on the canvas (a dragged line beats a tap-dot)
local function template()
	local best, bs = nil, 0
	local tgt = target()
	if tgt and type(tgt.commands) == "table" then
		for i, c in ipairs(tgt.commands) do
			local s = scoreCmd(c)
			if s >= bs and s > 0 then best, bs = c, s end
			if i > 400 then break end
		end
	end
	if best and bs >= tplScore then
		tplCache = copyShallow(best)
		tplScore = bs
	end
	return tplCache or FALLBACK
end

local function clampX(x)
	x = math.floor(x + 0.5)
	if x < 0 then return 0 end
	if x > CANVAS.w - 1 then return CANVAS.w - 1 end
	return x
end

local function clampY(y)
	y = math.floor(y + 0.5)
	if y < 0 then return 0 end
	if y > CANVAS.h - 1 then return CANVAS.h - 1 end
	return y
end

-- list of {x, y} from any of the three point formats the game may use
local function flatPts(p)
	local out = {}
	if type(p) ~= "table" then return out end
	if typeof(p[1]) == "Vector2" then
		for i, v in ipairs(p) do out[i] = { v.X, v.Y } end
	elseif type(p[1]) == "table" then
		for i, v in ipairs(p) do out[i] = { v[1], v[2] } end
	else
		for i = 1, #p - 1, 2 do out[#out + 1] = { p[i], p[i + 1] } end
	end
	return out
end

-- does the game's "length" mean the whole path length ("path") or the x extent ("dx")?
-- learned from YOUR real stroke; nil = unknown (then only 2-point strokes are used)
local lenMode, lenModeFor = nil, nil
local function inferLenMode(tpl)
	if lenModeFor == tpl then return lenMode end
	lenModeFor, lenMode = tpl, nil
	local pts = flatPts(tpl.points)
	if #pts >= 3 and type(tpl.length) == "number" then
		local path = 0
		for i = 2, #pts do
			path = path + math.sqrt((pts[i][1] - pts[i - 1][1]) ^ 2 + (pts[i][2] - pts[i - 1][2]) ^ 2)
		end
		local dx = math.abs(pts[#pts][1] - pts[1][1])
		if path > 1 then
			local ep = math.abs(tpl.length - path) / path
			local ed = math.abs(tpl.length - dx) / math.max(dx, 1)
			if ep <= 0.25 and ep <= ed then lenMode = "path"
			elseif ed <= 0.25 then lenMode = "dx" end
		end
	end
	return lenMode
end

-- generic stroke builder: pts = { {x,y}, {x,y}, ... } in drawing order
local function buildCmd(tpl, pts, r, g, b, size, human)
	local cmd = {}
	for k, v in pairs(tpl) do
		local ty = type(v)
		if ty == "number" or ty == "boolean" or ty == "string" then cmd[k] = v
		elseif ty == "table" then cmd[k] = {} end
	end
	if cmd.erase ~= nil then cmd.erase = false end
	-- opacity is intentionally NOT overridden: it keeps the scale the game uses

	local P = {}
	for _, p in ipairs(pts) do
		local x, y = clampX(p[1]), clampY(p[2])
		local q = P[#P]
		if not q or q[1] ~= x or q[2] ~= y then P[#P + 1] = { x, y } end
	end
	if #P == 0 then P[1] = { 0, 0 } end
	if #P == 1 then P[2] = { P[1][1], P[1][2] } end

	cmd.size = math.max(1, math.floor(size + 0.5))
	local len
	if #P == 2 or inferLenMode(tpl) == "dx" then
		len = math.abs(P[#P][1] - P[1][1])
	else
		len = 0
		for i = 2, #P do
			len = len + math.sqrt((P[i][1] - P[i - 1][1]) ^ 2 + (P[i][2] - P[i - 1][2]) ^ 2)
		end
	end
	cmd.length = math.max(1, math.floor(len + 0.5))

	local unit = false
	if type(tpl.color) == "table" then
		for _, v in pairs(tpl.color) do
			if type(v) == "number" and v ~= math.floor(v) then unit = true end
		end
	end
	if typeof(tpl.color) == "Color3" then
		cmd.color = Color3.fromRGB(r, g, b)
	elseif unit then
		cmd.color = { r / 255, g / 255, b / 255 }
	else
		cmd.color = { r, g, b }
	end

	local p = tpl.points
	local nested = type(p) == "table" and type(p[1]) == "table"
	local vec = type(p) == "table" and typeof(p[1]) == "Vector2"
	local out = {}
	for _, q in ipairs(P) do
		if vec then out[#out + 1] = Vector2.new(q[1], q[2])
		elseif nested then out[#out + 1] = { q[1], q[2] }
		else out[#out + 1] = q[1]; out[#out + 1] = q[2] end
	end
	cmd.points = out

	if type(tpl.widths) == "table" then
		-- v5.7: full width (255) so the brush really is `size` wide (no gaps between cells)
		local wv = 255
		for _, w in pairs(tpl.widths) do
			if type(w) == "number" and w > wv then wv = w end
		end
		local ws = {}
		for i = 1, #P do
			local m = 1
			if human then
				-- pressure: lighter at both ends, small random variation in between
				m = (i == 1 or i == #P) and 0.9 or (0.95 + 0.05 * rng:NextNumber())
			end
			ws[i] = math.max(1, math.floor(wv * m + 0.5))
		end
		cmd.widths = ws
	end
	ours[cmd] = true
	return cmd
end

local function makeStroke(tpl, x1, y, x2, r, g, b, size)
	return buildCmd(tpl, { { x1, y }, { x2, y } }, r, g, b, size, false)
end

--=========================================================
-- 4) PACK + RENDER + FIRE
--=========================================================
local lastPackErr = ""

local function candidateNames()
	local out, seen = {}, {}
	local function add(n)
		if codec and type(codec[n]) == "function" and not seen[n] then
			seen[n] = true
			out[#out + 1] = n
		end
	end
	for _, n in ipairs({ "Pack", "Encode", "Serialize", "Serialise", "Compress", "ToBuffer",
		"Write", "Dump", "Save", "Export", "Build", "Stringify" }) do add(n) end
	for _, n in ipairs(listFns(codec)) do
		local l = n:lower()
		if (l:find("pack") or l:find("encod") or l:find("serial") or l:find("write")
			or l:find("buff") or l:find("compress"))
			and not l:find("unpack") and not l:find("decod") then
			add(n)
		end
	end
	return out
end

local function tryPack(d)
	if not codec then lastPackErr = "codec module not found" return nil, lastPackErr end
	local errs = {}

	if packer.fn then
		local args = {}
		if packer.self then args[#args + 1] = codec end
		args[#args + 1] = d
		for _, e in ipairs(packer.extra) do args[#args + 1] = e end
		local ok, res = pcall(packer.fn, table.unpack(args))
		if ok and typeof(res) == "buffer" then return res end
		errs[#errs + 1] = "learned " .. tostring(packer.name) .. ": " .. tostring(ok and typeof(res) or res)
	end

	local names = candidateNames()
	if #names == 0 then
		errs[#errs + 1] = "no pack-like function in codec (press DUMP)"
	end
	for _, name in ipairs(names) do
		local pk = codec[name]
		local variants = {
			function() return pk(d) end,
			function() return pk(codec, d) end,
			function() return pk(d, learned.n) end,
			function() return pk(codec, d, learned.n) end,
		}
		for i = 1, #variants do
			local ok, res = pcall(variants[i])
			if ok and typeof(res) == "buffer" then
				packer.fn = pk
				packer.name = name
				packer.self = (i == 2 or i == 4)
				packer.extra = (i >= 3) and { learned.n } or {}
				return res
			end
			errs[#errs + 1] = name .. "#" .. i .. ": " .. tostring(ok and typeof(res) or res)
		end
	end
	lastPackErr = table.concat(errs, " | ")
	return nil, lastPackErr
end

local function setCommands(t, cmds)
	if type(t.commands) == "table" then
		local c = t.commands
		for i = #c, 1, -1 do c[i] = nil end
		for i = 1, #cmds do c[i] = cmds[i] end
	else
		t.commands = cmds
	end
end

local function snapshot(t)
	local c = {}
	if t and type(t.commands) == "table" then
		for i, v in ipairs(t.commands) do c[i] = v end
	end
	return c
end

local function shortErr(e)
	e = tostring(e)
	e = e:gsub("^[%w_%.%-%s']+:%d+: ", "")
	return string.sub(e, 1, 60)
end

-- a method of the instance/class, or nil
local function method(obj, name)
	if obj == nil then return nil end
	local ok, f = pcall(function() return obj[name] end)
	if ok and type(f) == "function" then return f end
	return nil
end

-- ask the game to redraw from its state (uses the REAL instance)
local function refreshView(obj, tgt, rep)
	for _, nm in ipairs({ "Refresh", "Render", "Redraw" }) do
		local f = method(obj, nm)
		if f then
			local ok1, e1 = pcall(f, obj)
			if ok1 then rep[#rep + 1] = nm .. "():ok" return true end
			rep[#rep + 1] = nm .. "():" .. shortErr(e1)
			local ok2, e2 = pcall(f, obj, tgt)
			if ok2 then rep[#rep + 1] = nm .. "(d):ok" return true end
			rep[#rep + 1] = nm .. "(d):" .. shortErr(e2)
		end
	end
	return false
end

-- returns ok, report, viaApi
local function render(cmds, buf, clearFirst, progress)
	if not inst then findInstanceGC() end
	local tgt = target()
	if not tgt then return false, "no canvas captured (draw ONE stroke, then RE-HOOK)", false end

	local obj = inst or ctrl
	local orig = snapshot(tgt)
	local rep, okAny, viaApi = {}, false, false

	if not inst then rep[#rep + 1] = "WARN no instance (draw 1 stroke, RE-HOOK)" end

	-- A) the game's own API: inst:Append(stroke) = Inject + _flush
	local app = inst and method(inst, "Append")
	if app then
		if clearFirst then
			setCommands(tgt, {})
			refreshView(inst, tgt, {})
		end
		local done, firstErr = 0, nil
		for i, c in ipairs(cmds) do
			local ok, err = pcall(app, inst, c)
			if ok then
				done = done + 1
			else
				firstErr = err
				break
			end
			if i % 25 == 0 then
				task.wait()
				if progress then pcall(progress, i, #cmds) end
			end
		end
		if done == #cmds then
			okAny, viaApi = true, true
			rep[#rep + 1] = "Append:ok(" .. done .. ")"
		else
			rep[#rep + 1] = "Append:" .. shortErr(firstErr) .. " (" .. done .. "/" .. #cmds .. ")"
			setCommands(tgt, orig)
		end
	end

	-- B) put the strokes in the state, then ask the game to redraw
	if not okAny then
		local merged = clearFirst and {} or snapshot(tgt)
		for _, c in ipairs(cmds) do merged[#merged + 1] = c end
		setCommands(tgt, merged)

		okAny = refreshView(obj, tgt, rep)

		if not okAny then
			local f = method(obj, "Load")
			if f then
				local ok3, e3 = pcall(f, obj, tgt)
				if ok3 then okAny = true rep[#rep + 1] = "Load(d):ok"
				else rep[#rep + 1] = "Load(d):" .. shortErr(e3) end
			end
		end

		if not okAny and buf then
			local f = method(obj, "LoadPicture")
			if f then
				local ok4, e4 = pcall(f, obj, buf)
				if ok4 then okAny = true rep[#rep + 1] = "LoadPicture:ok"
				else rep[#rep + 1] = "LoadPicture:" .. shortErr(e4) end
			end
		end

		-- C) replay the exact call the game itself made
		if not okAny and renderFn and liveArgs then
			local slot, n = nil, liveArgN or 0
			local a = {}
			for i = 1, n do
				a[i] = liveArgs[i]
				if not slot and isDrawing(liveArgs[i]) then slot = i end
			end
			if slot then a[slot] = tgt else n = n + 1 a[n] = tgt end
			local ok5, e5 = pcall(renderFn, table.unpack(a, 1, n))
			if ok5 then okAny = true rep[#rep + 1] = "replay:" .. tostring(renderFnName) .. ":ok"
			else rep[#rep + 1] = "replay:" .. shortErr(e5) end
		end

		if not okAny then setCommands(tgt, orig) end
	end

	return okAny, table.concat(rep, " ; "), viaApi
end

local function fireBuf(buf)
	if not (draft and buf) then return false end
	return (pcall(function() draft:FireServer(learned.tag, learned.n, buf) end))
end

--=========================================================
-- 5) HTTP + PNG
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
		local ok, res = pcall(fn, { Url = url, Method = "GET", Headers = headers })
		if ok and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then
			return res.Body
		end
	end
	local ok2, b = pcall(function() return game:HttpGetAsync(url) end)
	if ok2 and type(b) == "string" and #b > 0 then return b end
	return nil
end

local DEC = (function()
local LBASE  = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local LEXTRA = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local DBASE  = {1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local DEXTRA = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
-- standard code-length alphabet order (RFC 1951)
local CL_ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
local OUT_CAP = 2000000

-- zlib stream (2-byte header + deflate + adler32) -> bytes
local function inflate(data)
	local dataLen = #data
	local pos = 1
	-- skip the zlib header (CMF/FLG); FDICT adds 4 more bytes
	if dataLen >= 2 then
		local cmf, flg = string.byte(data, 1), string.byte(data, 2)
		if cmf % 16 == 8 and (cmf * 256 + flg) % 31 == 0 then
			pos = 3
			if math.floor(flg / 32) % 2 == 1 then pos = 7 end
		end
	end

	local bitbuf, bitcnt = 0, 0
	local eof = false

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
		-- v5.6: yield now and then so big images do not freeze the game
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
			if c > 0 and code - first < c then
				return syms[index + code - first + 1]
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
			local ln = string.byte(data, pos) + string.byte(data, pos + 1) * 256
			pos = pos + 4
			local avail = dataLen - pos + 1
			if avail < ln then ln = avail; eof = true end
			for _ = 1, ln do put(string.byte(data, pos)); pos = pos + 1 end
			if eof then break end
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
				if eof then break end
				local cc, cs = buildTree(cl, 19)
				local lens, total, i = {}, hlit + hdist, 1
				while i <= total do
					local s = decode(cc, cs)
					if s == nil then eof = true; break end
					if s < 16 then
						lens[i] = s; i = i + 1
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
					if eof then break end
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
	local need = (stride + 1) * H
	if #raw < (stride + 1) then return nil, "no image data" end
	local partial = #raw < need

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
-- 6) LOADERS (no interlace flag!)
--    fitName: "inside" (keep ratio) or "cover" (crop to canvas ratio)
--=========================================================
local function sourcesFor(url, w, h, fitName)
	local e = urlEncode(url)
	return {
		("https://wsrv.nl/?url=%s&output=png&w=%d&h=%d&fit=%s&we"):format(e, w, h, fitName),
		("https://images.weserv.nl/?url=%s&output=png&w=%d&h=%d&fit=%s&we"):format(e, w, h, fitName),
		("https://wsrv.nl/?url=%s&output=png"):format(e),
		("https://api.allorigins.win/raw?url=%s"):format(e),
	}
end

local function fromURL(url, w0, report, fitName)
	fitName = fitName or "inside"
	local function boxFor(w)
		if fitName == "cover" then
			return { w = w, h = math.floor(w * CANVAS.h / CANVAS.w + 0.5) }
		end
		return { w = w, h = w }
	end
	local tries = { boxFor(w0), boxFor(96), boxFor(64) }
	local lastErr, partialImg = "no source answered", nil
	for t, size in ipairs(tries) do
		local list = sourcesFor(url, size.w, size.h, fitName)
		for i, u in ipairs(list) do
			report(("fetch %d.%d (%dx%d)"):format(t, i, size.w, size.h))
			task.wait(0.05)
			local body = httpBody(u)
			if body then
				if pngLooksOk(body) then
					report("decoding... (big images take a few seconds)")
					local okD, img, derr = pcall(decodePNG, body)
					if okD and img then
						if not img.partial then return img end
						partialImg = img
						lastErr = "partial decode"
					else
						lastErr = "decode: " .. tostring(okD and derr or img)
					end
				else
					lastErr = "not a complete PNG (" .. #body .. "b)"
				end
			else
				lastErr = "no response"
			end
		end
	end
	if partialImg then return partialImg end
	return nil, lastErr
end

--=========================================================
-- 7) STROKES FROM PIXELS
--    Quality presets + Area modes + smart merging
--=========================================================
-- levels = color levels per channel (0 = full color)
-- tol    = merge neighbours whose color differs by <= tol (per channel)
-- samples= NxN smoothing samples inside each cell
-- skip   = "white" threshold used by Skip white
-- over   = brush size relative to row height (>1 = slight overlap, no gaps)
-- res    = source pixels per grid column requested from the image server
local QUALITY = {
	{ name = "FAST",  levels = 4,  tol = 0,  samples = 1, skip = 192, over = 1.05, res = 2, maxW = 240,
	  note = "4 levels/channel (old look), fastest" },
	{ name = "GOOD",  levels = 8,  tol = 14, samples = 2, skip = 220, over = 1.08, res = 2, maxW = 280,
	  note = "8 levels + smart merge + smoothing" },
	{ name = "HD",    levels = 16, tol = 10, samples = 2, skip = 232, over = 1.10, res = 2, maxW = 320,
	  note = "16 levels + smart merge + smoothing (use Detail 90-140)" },
	{ name = "ULTRA", levels = 0,  tol = 8,  samples = 3, skip = 240, over = 1.10, res = 2, maxW = 360,
	  note = "full color + 3x3 smoothing (slow: use Detail 100-200)" },
}
local qIdx = 2

local AREAS = {
	{ name = "FIT",     note = "whole image inside the canvas, keeps ratio (NOT full board)" },
	{ name = "FULL",    note = "fills the ENTIRE board, keeps ratio (edges get cropped)" },
	{ name = "STRETCH", note = "fills the ENTIRE board, nothing cropped (image stretched)" },
}
local areaIdx = 1

-- brush thickness relative to the cell size (cover > 1 = strokes overlap, no gaps)
local BRUSH = {
	{ name = "x1.0",  cover = 1.0 },
	{ name = "x1.25", cover = 1.25 },
	{ name = "x1.5",  cover = 1.5 },
	{ name = "x2.0",  cover = 2.0 },
}
local brushIdx = 2

local function quantLevels(v, levels)
	if levels and levels > 1 then
		local step = 255 / (levels - 1)
		v = math.floor(v / step + 0.5) * step
	end
	v = math.floor(v + 0.5)
	if v < 0 then return 0 elseif v > 255 then return 255 end
	return v
end

-- returns: dest rect on the canvas (ox, oy, rw, rh) + source rect in the image (sx0, sy0, sw, sh)
local function region(img)
	if areaIdx == 1 then
		local s = math.min(CANVAS.w / img.w, CANVAS.h / img.h)
		local rw, rh = img.w * s, img.h * s
		return (CANVAS.w - rw) / 2, (CANVAS.h - rh) / 2, rw, rh, 0, 0, img.w, img.h
	elseif areaIdx == 2 then
		local ca, ia = CANVAS.w / CANVAS.h, img.w / img.h
		local sw, sh = img.w, img.h
		if ia > ca then sw = img.h * ca else sh = img.w / ca end
		return 0, 0, CANVAS.w, CANVAS.h, (img.w - sw) / 2, (img.h - sh) / 2, sw, sh
	end
	return 0, 0, CANVAS.w, CANVAS.h, 0, 0, img.w, img.h
end

local function rowsFor(img, cols)
	local _, _, rw, rh = region(img)
	return math.max(2, math.floor(cols * rh / rw + 0.5))
end

-- grid of averaged colors (heavy part: computed once per grid size)
-- cell = { r, g, b, qr, qg, qb } or false (transparent / skipped white)
local function sampleGrid(img, cols, rows, skipWhite, Q)
	local _, _, _, _, sx0, sy0, sw, sh = region(img)
	local ns = Q.samples
	local maxX, maxY = img.w - 1, img.h - 1
	local grid = {}
	for gy = 0, rows - 1 do
		local line = {}
		grid[gy] = line
		for gx = 0, cols - 1 do
			local sr, sg, sb, sa, cnt = 0, 0, 0, 0, 0
			for jy = 1, ns do
				local py = math.floor(sy0 + (gy + (jy - 0.5) / ns) * sh / rows)
				if py > maxY then py = maxY elseif py < 0 then py = 0 end
				for jx = 1, ns do
					local px = math.floor(sx0 + (gx + (jx - 0.5) / ns) * sw / cols)
					if px > maxX then px = maxX elseif px < 0 then px = 0 end
					local r, g, b, a = img.get(px, py)
					a = a or 255
					local w = 255 - a
					-- composite over white so semi-transparent pixels look right
					sr = sr + (r * a + 255 * w) / 255
					sg = sg + (g * a + 255 * w) / 255
					sb = sb + (b * a + 255 * w) / 255
					sa = sa + a
					cnt = cnt + 1
				end
			end
			local c = false
			if sa / cnt >= 40 then
				local r, g, b = sr / cnt, sg / cnt, sb / cnt
				if not (skipWhite and r > Q.skip and g > Q.skip and b > Q.skip) then
					c = { r, g, b,
						quantLevels(r, Q.levels), quantLevels(g, Q.levels), quantLevels(b, Q.levels) }
				end
			end
			line[gx] = c
		end
		if gy % 8 == 0 then task.wait() end
	end
	return grid
end

-- horizontal runs of similar color -> strokes (cheap: can be redone with a new tol)
local function makeRuns(img, grid, cols, rows, Q, tol, human)
	local tpl = template()
	local ox, oy, rw, rh = region(img)
	local cw, chh = rw / cols, rh / rows
	local cover = BRUSH[brushIdx].cover
	local size = math.max(2, math.max(cw, chh) * cover)
	local rad = size / 2
	local ext = size * 0.18          -- caps reach a bit into the neighbours (no notches)
	local o = (tol <= 0) and 3 or 0     -- tol 0: compare quantized colors, else raw colors
	local cmds = {}
	for gy = 0, rows - 1 do
		local line = grid[gy]
		local y = oy + (gy + 0.5) * chh
		local gx = 0
		while gx < cols do
			local c = line[gx]
			if not c then
				gx = gx + 1
			else
				local first = gx
				local b1, b2, b3 = c[o + 1], c[o + 2], c[o + 3]
				local s1, s2, s3, n = b1, b2, b3, 1
				while gx + 1 < cols do
					local nx = line[gx + 1]
					if not nx then break end
					local n1, n2, n3 = nx[o + 1], nx[o + 2], nx[o + 3]
					if math.abs(n1 - b1) <= tol and math.abs(n2 - b2) <= tol and math.abs(n3 - b3) <= tol then
						gx = gx + 1
						s1, s2, s3, n = s1 + n1, s2 + n2, s3 + n3, n + 1
					else
						break
					end
				end
				local r = quantLevels(s1 / n, Q.levels)
				local g = quantLevels(s2 / n, Q.levels)
				local b = quantLevels(s3 / n, Q.levels)
				local left = ox + first * cw
				local right = ox + (gx + 1) * cw
				local x1 = left - ext + rad
				local x2 = right + ext - rad
				if x2 < x1 then
					local mid = (left + right) / 2
					x1, x2 = mid, mid
				end
				if human then
					cmds[#cmds + 1] = { x1 = x1, x2 = x2, y = y, r = r, g = g, b = b, size = size,
						gy = gy, chh = chh, cx = (x1 + x2) / 2, len = x2 - x1 }
				else
					cmds[#cmds + 1] = makeStroke(tpl, x1, y, x2, r, g, b, size)
				end
				gx = gx + 1
			end
		end
		if gy % 32 == 0 then task.wait() end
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

-- returns drawing, buffer, info, reason
--   success      : d, buf, info
--   pack failed  : d, nil, info, packError
--   failure      : nil, nil, info|nil, reason
-- auto (or detail <= 0): start from the finest grid and shrink until it fits the game's caps
local function fit(img, detail, skipWhite, auto, opts)
	local Q = QUALITY[qIdx]
	local maxC, maxB = limits()
	local human = opts and opts.human
	if opts and opts.cap then maxC = math.min(maxC, opts.cap) end
	local cols
	if auto or detail <= 0 then
		auto = true
		cols = math.clamp(math.floor(Q.maxW / Q.res), 8, MAXDETAIL)
	else
		cols = math.clamp(math.floor(detail), 8, MAXDETAIL)
	end
	local tol = Q.tol
	local tolCap = auto and (Q.tol + 8) or 36
	local tolStep = auto and 8 or 12
	local last, reason
	local grid, gridCols
	for _ = 1, 14 do
		local rows = rowsFor(img, cols)
		if gridCols ~= cols then
			grid = sampleGrid(img, cols, rows, skipWhite, Q)
			gridCols = cols
		end
		local cmds = makeRuns(img, grid, cols, rows, Q, tol, human)
		if #cmds == 0 then return nil, nil, nil, "nothing to draw" end
		last = { cols = cols, rows = rows, cmds = #cmds, tol = tol, quality = Q.name,
			area = AREAS[areaIdx].name, auto = auto }
		local shrink = 0.85
		if #cmds <= maxC then
			if human then return cmds, nil, last end
			local d = newDrawing(cmds)
			local buf, perr = tryPack(d)
			last.bytes = buf and buffer.len(buf) or 0
			if buf then
				if last.bytes <= maxB then return d, buf, last end
				reason = "over bytes"
			else
				return d, nil, last, perr
			end
		else
			reason = "over cmds"
			-- strokes grow ~ with cols^2: jump close to the right size
			shrink = math.clamp(math.sqrt(maxC / #cmds) * 0.97, 0.6, 0.92)
		end
		-- too many strokes: merge similar neighbours a bit harder first, then lower the grid
		if tol < tolCap then
			tol = math.min(tolCap, tol + tolStep)
		else
			cols = math.max(8, math.floor(cols * shrink))
		end
	end
	return nil, nil, last, reason
end

--=========================================================
-- 8) UI (PlayerGui: no CoreGui capability needed)
--=========================================================
local gui
do
	local host = LP:WaitForChild("PlayerGui")
	local old = host:FindFirstChild("DMP_GUI")
	if old then old:Destroy() end
	gui = new("ScreenGui")
	gui.Name = "DMP_GUI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 10000
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = host
end

local main = new("Frame")
main.Size = UDim2.fromOffset(304, 368)
main.Position = UDim2.new(0, 20, 0, 90)
main.BackgroundColor3 = Color3.fromRGB(22, 22, 26)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui
new("UICorner", main).CornerRadius = UDim.new(0, 10)
local st = new("UIStroke")
st.Color = Color3.fromRGB(70, 70, 82)
st.Parent = main

local header = new("TextLabel")
header.Size = UDim2.new(1, 0, 0, 30)
header.BackgroundColor3 = Color3.fromRGB(32, 32, 40)
header.BorderSizePixel = 0
header.Text = "  DMP v" .. VERSION .. "   |   Image To Canvas"
header.TextColor3 = Color3.fromRGB(235, 235, 245)
header.Font = Enum.Font.GothamBold
header.TextSize = 13
header.TextXAlignment = Enum.TextXAlignment.Left
header.Parent = main
new("UICorner", header).CornerRadius = UDim.new(0, 10)

local closeBtn = new("TextButton")
closeBtn.Size = UDim2.fromOffset(26, 22)
closeBtn.Position = UDim2.new(1, -32, 0, 4)
closeBtn.BackgroundColor3 = Color3.fromRGB(150, 50, 50)
closeBtn.BorderSizePixel = 0
closeBtn.Text = "X"
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 12
closeBtn.Parent = header
new("UICorner", closeBtn).CornerRadius = UDim.new(0, 5)
closeBtn.MouseButton1Click:Connect(function() gui:Destroy() end)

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

local urlBox = new("TextBox")
urlBox.Size = UDim2.new(1, -20, 0, 30)
urlBox.Position = UDim2.new(0, 10, 0, 36)
urlBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
urlBox.BorderSizePixel = 0
urlBox.PlaceholderText = "Image URL"
urlBox.Text = ""
urlBox.ClearTextOnFocus = false
urlBox.TextColor3 = Color3.fromRGB(235, 235, 245)
urlBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 135)
urlBox.Font = Enum.Font.Gotham
urlBox.TextSize = 11
urlBox.TextXAlignment = Enum.TextXAlignment.Left
urlBox.Parent = main
new("UICorner", urlBox).CornerRadius = UDim.new(0, 6)
new("UIPadding", urlBox).PaddingLeft = UDim.new(0, 8)

local detailBox = new("TextBox")
detailBox.Size = UDim2.fromOffset(46, 26)
detailBox.Position = UDim2.new(0, 10, 0, 74)
detailBox.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
detailBox.BorderSizePixel = 0
detailBox.Text = "90"
detailBox.TextColor3 = Color3.fromRGB(235, 235, 245)
detailBox.Font = Enum.Font.GothamBold
detailBox.TextSize = 12
detailBox.Parent = main
new("UICorner", detailBox).CornerRadius = UDim.new(0, 6)

local dLbl = new("TextLabel")
dLbl.Size = UDim2.fromOffset(40, 26)
dLbl.Position = UDim2.new(0, 60, 0, 74)
dLbl.BackgroundTransparency = 1
dLbl.Text = "Detail"
dLbl.TextColor3 = Color3.fromRGB(150, 150, 165)
dLbl.Font = Enum.Font.Gotham
dLbl.TextSize = 11
dLbl.TextXAlignment = Enum.TextXAlignment.Left
dLbl.Parent = main

local clearBtn = new("TextButton")
clearBtn.Size = UDim2.fromOffset(82, 26)
clearBtn.Position = UDim2.new(0, 104, 0, 74)
clearBtn.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
clearBtn.BorderSizePixel = 0
clearBtn.Text = "Clear: OFF"
clearBtn.TextColor3 = Color3.fromRGB(160, 160, 175)
clearBtn.Font = Enum.Font.Gotham
clearBtn.TextSize = 11
clearBtn.Parent = main
new("UICorner", clearBtn).CornerRadius = UDim.new(0, 6)
local clearFirst = false
clearBtn.MouseButton1Click:Connect(function()
	clearFirst = not clearFirst
	clearBtn.Text = "Clear: " .. (clearFirst and "ON" or "OFF")
	clearBtn.TextColor3 = clearFirst and Color3.fromRGB(240, 170, 120) or Color3.fromRGB(160, 160, 175)
end)

local skipBtn = new("TextButton")
skipBtn.Size = UDim2.fromOffset(104, 26)
skipBtn.Position = UDim2.new(1, -114, 0, 74)
skipBtn.BackgroundColor3 = Color3.fromRGB(38, 38, 46)
skipBtn.BorderSizePixel = 0
skipBtn.Text = "Skip white: ON"
skipBtn.TextColor3 = Color3.fromRGB(120, 220, 160)
skipBtn.Font = Enum.Font.Gotham
skipBtn.TextSize = 11
skipBtn.Parent = main
new("UICorner", skipBtn).CornerRadius = UDim.new(0, 6)
local skipWhite = true
skipBtn.MouseButton1Click:Connect(function()
	skipWhite = not skipWhite
	skipBtn.Text = "Skip white: " .. (skipWhite and "ON" or "OFF")
	skipBtn.TextColor3 = skipWhite and Color3.fromRGB(120, 220, 160) or Color3.fromRGB(160, 160, 175)
end)

local function mkBtn(text, x, w, y, col)
	local b = new("TextButton")
	b.Size = UDim2.new(w, -6, 0, 30)
	b.Position = UDim2.new(x, 8, 0, y)
	b.BackgroundColor3 = col
	b.BorderSizePixel = 0
	b.Text = text
	b.TextColor3 = Color3.fromRGB(240, 240, 250)
	b.Font = Enum.Font.GothamBold
	b.TextSize = 11
	b.TextScaled = true
	local tc = new("UITextSizeConstraint")
	tc.MaxTextSize = 11
	tc.MinTextSize = 7
	tc.Parent = b
	b.Parent = main
	new("UICorner", b).CornerRadius = UDim.new(0, 6)
	return b
end

-- Row: Quality + Area + Brush
local QCOL = {
	Color3.fromRGB(70, 80, 100),
	Color3.fromRGB(46, 125, 90),
	Color3.fromRGB(100, 70, 150),
	Color3.fromRGB(170, 125, 40),
}
local ACOL = {
	Color3.fromRGB(60, 90, 120),
	Color3.fromRGB(150, 80, 60),
	Color3.fromRGB(150, 60, 110),
}
local BCOL = {
	Color3.fromRGB(80, 80, 95),
	Color3.fromRGB(60, 110, 140),
	Color3.fromRGB(70, 130, 130),
	Color3.fromRGB(150, 110, 60),
}
local qBtn = mkBtn("", 0, 0.36, 106, QCOL[qIdx])
local aBtn = mkBtn("", 0.36, 0.34, 106, ACOL[areaIdx])
local bBtn = mkBtn("", 0.70, 0.30, 106, BCOL[brushIdx])
local function paintQ()
	qBtn.Text = "Quality: " .. QUALITY[qIdx].name
	qBtn.BackgroundColor3 = QCOL[qIdx]
end
local function paintA()
	aBtn.Text = "Area: " .. AREAS[areaIdx].name
	aBtn.BackgroundColor3 = ACOL[areaIdx]
end
local function paintB()
	bBtn.Text = "Brush: " .. BRUSH[brushIdx].name
	bBtn.BackgroundColor3 = BCOL[brushIdx]
end
paintQ()
paintA()
paintB()

local printBtn = mkBtn("PRINT",      0, 0.34, 142, Color3.fromRGB(165, 95, 40))
local drawBtn  = mkBtn("DRAW",       0.34, 0.33, 142, Color3.fromRGB(40, 130, 76))
local dataBtn  = mkBtn("DATA",       0.67, 0.33, 142, Color3.fromRGB(58, 84, 128))
local dumpBtn  = mkBtn("DUMP",       0, 0.25, 176, Color3.fromRGB(90, 90, 60))
local testBtn  = mkBtn("TEST DOT",   0.25, 0.25, 176, Color3.fromRGB(84, 70, 120))
local refBtn   = mkBtn("RE-HOOK",    0.5, 0.25, 176, Color3.fromRGB(60, 70, 95))
local probeBtn = mkBtn("PROBE",      0.75, 0.25, 176, Color3.fromRGB(110, 70, 70))

logLbl = new("TextLabel")
logLbl.Size = UDim2.new(1, -20, 0, 108)
logLbl.Position = UDim2.new(0, 10, 0, 250)
logLbl.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
logLbl.BorderSizePixel = 0
logLbl.Text = "Ready. 1) draw ONE (dragged) stroke in the game  2) RE-HOOK  3) paste URL  4) HUMAN (looks hand-drawn) / PRINT / DRAW"
logLbl.TextColor3 = Color3.fromRGB(160, 200, 255)
logLbl.Font = Enum.Font.Code
logLbl.TextSize = 10
logLbl.TextXAlignment = Enum.TextXAlignment.Left
logLbl.TextYAlignment = Enum.TextYAlignment.Top
logLbl.TextWrapped = true
logLbl.Parent = main
new("UICorner", logLbl).CornerRadius = UDim.new(0, 6)
local lp = new("UIPadding", logLbl)
lp.PaddingLeft = UDim.new(0, 6)
lp.PaddingTop = UDim.new(0, 5)

qBtn.MouseButton1Click:Connect(function()
	qIdx = qIdx % #QUALITY + 1
	paintQ()
	local Q = QUALITY[qIdx]
	log("Quality " .. Q.name .. ": " .. Q.note)
end)

aBtn.MouseButton1Click:Connect(function()
	areaIdx = areaIdx % #AREAS + 1
	paintA()
	log("Area " .. AREAS[areaIdx].name .. ": " .. AREAS[areaIdx].note)
end)

bBtn.MouseButton1Click:Connect(function()
	brushIdx = brushIdx % #BRUSH + 1
	paintB()
	log("Brush " .. BRUSH[brushIdx].name .. " = stroke thickness vs cell size. Still dots/gaps -> raise it. Blurry -> lower it.")
end)

--=========================================================
-- 9) ACTIONS
--=========================================================
local cache = { key = nil, img = nil }

-- 0 = AUTO (finest grid that fits the game's caps)
local function getDetail()
	local t = tostring(detailBox.Text or ""):lower():gsub("%s", "")
	if t == "auto" or t == "max" or t == "0" then return 0 end
	return math.clamp(math.floor(tonumber(t) or 90), 8, MAXDETAIL)
end

local function getImage(detail)
	local text = (urlBox.Text or ""):gsub("%s", "")
	if #text < 2 then log("Paste a URL first.") return nil end
	if not text:match("^https?://") then log("Not a valid URL (must start with http).") return nil end

	detail = detail or getDetail()
	local Q = QUALITY[qIdx]
	local w0
	if detail <= 0 then
		w0 = Q.maxW
	else
		w0 = math.clamp(math.floor(detail * Q.res), 64, Q.maxW)
	end
	local fitName = (areaIdx == 2) and "cover" or "inside"
	local key = text .. "|" .. w0 .. "|" .. fitName
	if cache.img and cache.key == key then return cache.img end

	log("Loading...")
	local img, err = fromURL(text, w0, function(s) log(s) end, fitName)
	if not img then log("Load failed: " .. tostring(err)) return nil end
	cache.key, cache.img = key, img
	log("Image OK " .. img.w .. "x" .. img.h .. (img.partial and " (PARTIAL - result may be cut)" or ""))
	return img
end

local function needCanvas()
	if target() then return true end
	log("No canvas captured. Draw ONE stroke with the in-game pencil, wait 2s, then press RE-HOOK.")
	return false
end

testBtn.MouseButton1Click:Connect(function()
	spawnSafe(function()
		if not needCanvas() then return end
		local s = makeStroke(template(), CANVAS.w * 0.25, CANVAS.h / 2, CANVAS.w * 0.75, 255, 40, 40, 14)
		local ok, why, viaApi = render({ s }, nil, false)
		log(("TEST render=%s api=%s | %s"):format(tostring(ok), tostring(viaApi), tostring(why)))
	end)
end)

refBtn.MouseButton1Click:Connect(function()
	spawnSafe(function()
		ctrl = ctrl or findController()
		if ctrl then
			sniff(ctrl, 0)
			hookController(ctrl)
		end
		hookCodec()
		if not inst then findInstanceGC() end
		log(("live=%s instance=%s renderer=%s packer=%s"):format(tostring(live ~= nil),
			tostring(inst ~= nil), tostring(renderFnName), tostring(packer.name)))
	end)
end)

local function describe(t)
	local parts = {}
	for k, v in pairs(t) do
		local s
		if type(v) == "table" then
			local items = {}
			for i = 1, math.min(#v, 6) do items[#items + 1] = tostring(v[i]) end
			s = "{" .. table.concat(items, ",") .. (#v > 6 and ",.." or "") .. "}"
		else
			s = tostring(v)
		end
		parts[#parts + 1] = tostring(k) .. "=" .. s
	end
	table.sort(parts)
	return table.concat(parts, " ")
end

dumpBtn.MouseButton1Click:Connect(function()
	spawnSafe(function()
		log("DUMP -> console")
		local mc, mb = limits()
		print("[DMP] live", live ~= nil, "prio", livePrio, "instance", inst ~= nil, "renderer", renderFnName,
			"limits", mc, mb, "slot", learned.n, "tag", learned.tag,
			"identity", getidentity and getidentity() or "n/a")
		if codec then print("[DMP] codec fns: " .. table.concat(listFns(codec), " ")) end
		if ctrl then print("[DMP] ctrl fns: " .. table.concat(listFns(ctrl), " ")) end
		if inst then
			local keys = {}
			for k in pairs(inst) do
				if type(k) == "string" then keys[#keys + 1] = k end
			end
			table.sort(keys)
			print("[DMP] instance keys: " .. table.concat(keys, " "))
			print("[DMP] instance.Data == live:", rawget(inst, "Data") == live)
		end
		print("[DMP] learned packer:", packer.name, "self", packer.self, "extra", #packer.extra)
		local tpl = template()
		print("[DMP] template stroke: " .. describe(tpl))
		local tgt = target()
		if tgt then
			print("[DMP] live canvas: " .. describe({ v = tgt.v, width = tgt.width, height = tgt.height,
				commands = #tgt.commands }))
		end
		local probe = newDrawing({ makeStroke(tpl, 10, 10, 40, 255, 0, 0, 6) })
		if codec and codec.Validate then
			local ok, a, b = pcall(codec.Validate, probe)
			print("[DMP] Validate:", ok, a, b)
		end
		local buf, perr = tryPack(probe)
		print("[DMP] pack probe:", buf and ("ok " .. buffer.len(buf) .. "b") or ("FAIL " .. tostring(perr)))
	end)
end)

local function probeFn(label, f)
	if type(f) ~= "function" then return end
	local parts = { label }
	if debug and debug.info then
		local ok, n, va = pcall(debug.info, f, "a")
		if ok and n ~= nil then parts[#parts + 1] = "params=" .. tostring(n) .. (va and "+vararg" or "") end
	end
	if getconstants then
		local ok, cs = pcall(getconstants, f)
		if ok and type(cs) == "table" then
			local strs, seen, total = {}, {}, 0
			for _, c in pairs(cs) do
				if type(c) == "string" and #c <= 24 and not seen[c] then
					seen[c] = true
					total = total + #c + 1
					if total < 420 then strs[#strs + 1] = c end
				end
			end
			parts[#parts + 1] = "consts: " .. table.concat(strs, ",")
		end
	end
	print("[DMP] " .. table.concat(parts, " | "))
end

probeBtn.MouseButton1Click:Connect(function()
	spawnSafe(function()
		log("PROBE -> console")
		if ctrl then
			for _, n in ipairs({ "Render", "Refresh", "Load", "LoadPicture", "Append", "Inject", "Line",
				"Action", "Pack", "PackData", "Serialize", "Clear", "HistoryCount", "GetStats" }) do
				-- originals[n] = the real function; ctrl[n] may be our hook wrapper
				probeFn("ctrl." .. n, originals[n] or ctrl[n])
			end
		end
		if codec then
			for _, n in ipairs({ "Pack", "Plain", "Validate", "Blank" }) do
				probeFn("codec." .. n, originals[n] or codec[n])
			end
		end
		local tgt = target()
		if tgt and type(tgt.commands) == "table" then
			local kinds = {}
			for _, c in ipairs(tgt.commands) do
				local k = tostring(c.kind)
				kinds[k] = (kinds[k] or 0) + 1
			end
			local ks = {}
			for k, n in pairs(kinds) do ks[#ks + 1] = k .. "=" .. n end
			print("[DMP] command kinds: " .. table.concat(ks, " "))
		end
		print("[DMP] best template: " .. describe(template()))
	end)
end)

--=========================================================
-- DATA: full report -> console + clipboard. Does NOT draw.
--=========================================================
dataBtn.MouseButton1Click:Connect(function()
	spawnSafe(function()
		local detail = getDetail()
		local img = getImage(detail)
		if not img then return end
		log("Building data...")
		local d, buf, info, reason = fit(img, detail, skipWhite, detail <= 0)
		if not info then
			log("Fail: " .. tostring(reason) .. " (try Skip white: OFF)")
			return
		end

		local mc, mb = limits()
		local lines = {}
		local function add(s) lines[#lines + 1] = s end

		add(("=== DMP v%s DATA REPORT (not drawn) ==="):format(VERSION))
		add(("image: %dx%d%s | canvas: %dx%d"):format(img.w, img.h, img.partial and " (PARTIAL)" or "",
			CANVAS.w, CANVAS.h))
		add(("quality: %s | area: %s | brush: %s | detail: %s | skip white: %s"):format(info.quality,
			info.area, BRUSH[brushIdx].name, detail <= 0 and "AUTO" or tostring(detail), tostring(skipWhite)))
		add(("grid: %dx%d | merge tolerance used: %d"):format(info.cols, info.rows, info.tol))
		add(("strokes: %d (game limit %s)"):format(info.cmds, tostring(mc)))
		if buf then
			add(("packed buffer: %d bytes (game limit %s)"):format(info.bytes, tostring(mb)))
		else
			add("packed buffer: NONE (" .. tostring(reason) .. ")")
		end
		add(("packer: %s | instance: %s | canvas captured: %s"):format(tostring(packer.name),
			tostring(inst ~= nil), tostring(target() ~= nil)))

		if d and d.commands then
			local pal, order = {}, {}
			for _, c in ipairs(d.commands) do
				local col = c.color
				local key
				if type(col) == "table" then
					key = tostring(col[1]) .. "," .. tostring(col[2]) .. "," .. tostring(col[3])
				else
					key = tostring(col)
				end
				if not pal[key] then pal[key] = 0; order[#order + 1] = key end
				pal[key] = pal[key] + 1
			end
			table.sort(order, function(x, y) return pal[x] > pal[y] end)
			add(("distinct colors: %d | top colors:"):format(#order))
			for i = 1, math.min(10, #order) do
				add(("  %s  x%d"):format(order[i], pal[order[i]]))
			end
			add("sample strokes:")
			for i = 1, math.min(3, #d.commands) do
				add("  #" .. i .. " " .. describe(d.commands[i]))
			end
		end
		add("==============================")

		for _, l in ipairs(lines) do print("[DMP] " .. l) end

		local copied = false
		local clip = setclipboard or toclipboard
		if clip then copied = (pcall(clip, table.concat(lines, "\n"))) end

		log(("DATA OK | %s/%s | cmds=%d grid=%dx%d tol=%d | %s | report in console (F9)%s"):format(
			info.quality, info.area, info.cmds, info.cols, info.rows, info.tol,
			buf and (tostring(info.bytes) .. "b") or "no buffer", copied and " + clipboard" or ""))
	end)
end)

--=========================================================
-- PRINT (auto = finest grid, printer style) and DRAW (your Detail)
--=========================================================
local busy = false
local function runJob(auto)
	if busy then return end
	busy = true
	spawnSafe(function()
		local ok, err = pcall(function()
			local detail = auto and 0 or getDetail()
			local img = getImage(detail)
			if not img then return end
			if not needCanvas() then return end

			local label = auto and "PRINT" or "DRAW"
			log(label .. ": building strokes... (" .. QUALITY[qIdx].name .. " / "
				.. AREAS[areaIdx].name .. " / brush " .. BRUSH[brushIdx].name .. ")")
			task.wait(0.05)
			local d, buf, info, reason = fit(img, detail, skipWhite, auto)
			if not d then log("Fail: " .. tostring(reason) .. " (try Skip white: OFF)") return end

			if codec and codec.Validate then
				local okV, a, b = pcall(codec.Validate, d)
				if okV and a == false then print("[DMP] Validate says:", a, b) end
			end

			local function progress(i, n)
				log(("%s %d%%  (%d/%d strokes)  grid %dx%d"):format(label,
					math.floor(i * 100 / n), i, n, info.cols, info.rows))
			end

			-- 1) draw locally through the game's own controller (top to bottom, like a printer)
			local okR, why, viaApi = render(d.commands, buf, clearFirst, progress)
			-- 2) if the game did not take the strokes itself, also send the packed drawing
			local fired = false
			if not viaApi then fired = fireBuf(buf) end
			local packTxt = buf and tostring(info.bytes) .. "b"
				or ("PACK FAILED: " .. tostring(reason))
			log(("%s done | render=%s api=%s sent=%s | grid %dx%d cmds=%d %s | %s"):format(
				label, tostring(okR), tostring(viaApi), tostring(fired), info.cols, info.rows,
				info.cmds, packTxt, tostring(why)))
		end)
		busy = false
		if not ok then error(err, 0) end
	end)
end

printBtn.MouseButton1Click:Connect(function() runJob(true) end)
drawBtn.MouseButton1Click:Connect(function() runJob(false) end)

--=========================================================
-- 10) HUMAN MODE (v5.8)
--     Draws like a person: tile by tile, random sweep direction per area
--     (top->bottom, bottom->top, left->right, right->left), zig-zag stroke
--     direction, slightly wobbly brush strokes with varying pressure, and an
--     irregular rhythm (bursts + short pauses) spread over the time you choose.
--=========================================================
do
	local TOTALS = { 45, 60, 80, 90, 120 }
	local timeIdx = 3
	local CAPS = {
		{ n = 1200, name = "1200" }, { n = 2200, name = "2200" },
		{ n = 3500, name = "3500" }, { n = math.huge, name = "MAX" },
	}
	local capIdx = 2
	local curvy = true
	local humanBusy, humanCancel = false, false

	local humanBtn = mkBtn("", 0, 0.31, 214, Color3.fromRGB(30, 140, 110))
	local timeBtn  = mkBtn("", 0.31, 0.23, 214, Color3.fromRGB(70, 80, 110))
	local capBtn   = mkBtn("", 0.54, 0.23, 214, Color3.fromRGB(95, 80, 120))
	local shapeBtn = mkBtn("", 0.77, 0.23, 214, Color3.fromRGB(90, 100, 80))

	local function paint()
		humanBtn.Text = humanBusy and "STOP" or "HUMAN"
		humanBtn.BackgroundColor3 = humanBusy and Color3.fromRGB(170, 60, 60) or Color3.fromRGB(30, 140, 110)
		timeBtn.Text = "Time: " .. TOTALS[timeIdx] .. "s"
		capBtn.Text = "Cap: " .. CAPS[capIdx].name
		shapeBtn.Text = curvy and "Shape: CURVY" or "Shape: LINE"
	end
	paint()

	timeBtn.MouseButton1Click:Connect(function()
		timeIdx = timeIdx % #TOTALS + 1
		paint()
		log("Time = " .. TOTALS[timeIdx] .. "s TOTAL from the click (image prep + drawing). Drawing speed adapts to it.")
	end)
	capBtn.MouseButton1Click:Connect(function()
		capIdx = capIdx % #CAPS + 1
		paint()
		log("Cap = max strokes in HUMAN mode. Lower = longer, calmer, more hand-made strokes; higher = more detail.")
	end)
	shapeBtn.MouseButton1Click:Connect(function()
		curvy = not curvy
		paint()
		log(curvy and "Shape CURVY: wobbly multi-point brush strokes (falls back to LINE by itself if the game refuses them)."
			or "Shape LINE: two-point strokes (slightly slanted).")
	end)

	-- per-stroke random look (decided once, so the fallback stroke matches)
	local function finalize(s)
		s.size2 = s.size * (0.93 + 0.14 * rng:NextNumber())
		s.y0 = s.y + (rng:NextNumber() - 0.5) * 0.22 * s.chh
		s.slant = (rng:NextNumber() - 0.5) * 0.3 * s.chh
	end

	local function straight(tpl, s)
		local a, b = { s.x1, s.y0 }, { s.x2, s.y0 + s.slant }
		local pts = s.rev and { b, a } or { a, b }
		return buildCmd(tpl, pts, s.r, s.g, s.b, s.size2, false)
	end

	local function curved(tpl, s)
		local len = s.x2 - s.x1
		if len < 14 or not inferLenMode(tpl) then return straight(tpl, s) end
		local step = 9 + rng:NextNumber() * 10
		local n = math.max(3, math.floor(len / step) + 1)
		local amp = math.max(0.5, 0.16 * s.chh)
		local pts, yy = {}, s.y0
		for i = 1, n do
			local x = s.x1 + len * (i - 1) / (n - 1)
			if i > 1 and i < n then x = x + (rng:NextNumber() - 0.5) * step * 0.3 end
			yy = math.clamp(yy + (rng:NextNumber() - 0.5) * amp * 1.3, s.y0 - amp, s.y0 + amp)
			pts[i] = { x, yy }
		end
		if s.rev then
			local rv = {}
			for i = #pts, 1, -1 do rv[#rv + 1] = pts[i] end
			pts = rv
		end
		return buildCmd(tpl, pts, s.r, s.g, s.b, s.size2, true)
	end

	-- area by area, random sweep direction inside each area
	local function orderHuman(specs)
		local W, H = CANVAS.w, CANVAS.h
		local tcols = math.max(2, math.floor(W / 170 + 0.5))
		local trows = math.max(2, math.floor(H / 150 + 0.5))
		local tiles = {}
		for _, s in ipairs(specs) do
			local tx = math.clamp(math.floor(s.cx / W * tcols), 0, tcols - 1)
			local ty = math.clamp(math.floor(s.y / H * trows), 0, trows - 1)
			local key = ty * tcols + tx
			local t = tiles[key]
			if not t then
				t = { tx = tx, ty = ty, list = {} }
				tiles[key] = t
			end
			t.list[#t.list + 1] = s
		end
		local pool = {}
		for _, t in pairs(tiles) do pool[#pool + 1] = t end
		if #pool == 0 then return {} end

		-- wander from area to area (mostly to a neighbour, sometimes jump)
		local order = {}
		local cur = table.remove(pool, rng:NextInteger(1, #pool))
		order[1] = cur
		while #pool > 0 do
			local c = cur
			table.sort(pool, function(a, b)
				local da = (a.tx - c.tx) ^ 2 + (a.ty - c.ty) ^ 2
				local db = (b.tx - c.tx) ^ 2 + (b.ty - c.ty) ^ 2
				return da < db
			end)
			local k = (#pool >= 2 and rng:NextNumber() < 0.3) and 2 or 1
			cur = table.remove(pool, k)
			order[#order + 1] = cur
		end

		local result = {}
		for _, t in ipairs(order) do
			local mode = rng:NextInteger(1, 4)   -- 1 down, 2 up, 3 right, 4 left
			local flip = rng:NextNumber() < 0.5
			for _, s in ipairs(t.list) do
				local noise = rng:NextNumber() - 0.5
				if mode == 1 or mode == 2 then
					s.rev = ((s.gy % 2) == 1) ~= flip          -- zig-zag like a hand filling an area
					local dirSign = s.rev and -1 or 1
					local row = (mode == 1) and s.gy or -s.gy
					s.k = row + noise * 1.6 + dirSign * (s.cx / W - 0.5) * 0.9
				elseif mode == 3 then
					s.rev = rng:NextNumber() < 0.2
					s.k = s.cx + noise * 34
				else
					s.rev = rng:NextNumber() >= 0.2
					s.k = -s.cx + noise * 34
				end
			end
			table.sort(t.list, function(a, b) return a.k < b.k end)
			for _, s in ipairs(t.list) do
				finalize(s)
				result[#result + 1] = s
			end
		end
		return result
	end

	-- when each stroke should appear: uneven speed, long strokes take longer, short pauses
	local function buildTimes(items, drawT)
		local n = #items
		local w, total, speed = {}, 0, 1
		for i = 1, n do
			if i % 40 == 1 then speed = math.clamp(speed + (rng:NextNumber() - 0.5) * 0.7, 0.55, 1.7) end
			local wi = (0.5 + math.min(items[i].len, 160) / 60) * (0.6 + 0.9 * rng:NextNumber()) / speed
			w[i] = wi
			total = total + wi
		end
		local pauseAt, pauseTotal = {}, 0
		for _ = 1, math.floor(drawT / 11) do
			local idx = rng:NextInteger(math.max(1, math.floor(n * 0.04)), math.max(1, n))
			local d = 0.35 + rng:NextNumber() * 1.1
			pauseAt[idx] = (pauseAt[idx] or 0) + d
			pauseTotal = pauseTotal + d
		end
		local pscale = 1
		if pauseTotal > drawT * 0.14 then pscale = drawT * 0.14 / pauseTotal end
		local activeT = drawT - pauseTotal * pscale
		local times, acc, pacc = {}, 0, 0
		for i = 1, n do
			pacc = pacc + (pauseAt[i] or 0) * pscale
			acc = acc + w[i]
			times[i] = acc / total * activeT + pacc
		end
		return times
	end

	local function humanDraw(items, times, progress)
		if not inst then findInstanceGC() end
		local tgt = target()
		if not tgt then return false, "no canvas captured (draw ONE stroke, then RE-HOOK)" end
		local app = inst and method(inst, "Append")
		if not app then return false, "game Append API not found (draw ONE stroke, then RE-HOOK)" end
		local tpl = template()
		if clearFirst then
			setCommands(tgt, {})
			refreshView(inst, tgt, {})
		end
		local n = #items
		local i, now, fails, done, lastLog = 1, 0, 0, 0, 0
		local lineOnly = not curvy
		while i <= n do
			if humanCancel or not gui.Parent then
				return false, ("stopped at %d/%d"):format(done, n), lineOnly
			end
			now = now + task.wait()
			local burst = 0
			while i <= n and times[i] <= now and burst < 10 do
				local s = items[i]
				local ok = pcall(function()
					app(inst, lineOnly and straight(tpl, s) or curved(tpl, s))
				end)
				if not ok and not lineOnly then
					lineOnly = true     -- the game refused the wobbly strokes: use plain ones from now on
					ok = pcall(function() app(inst, straight(tpl, s)) end)
				end
				if ok then
					done, fails = done + 1, 0
				else
					fails = fails + 1
					if fails >= 6 then return false, "Append keeps failing at stroke " .. i, lineOnly end
				end
				i, burst = i + 1, burst + 1
			end
			if now - lastLog >= 1 then
				lastLog = now
				progress(done, n, now)
			end
		end
		return true, ("%d/%d strokes"):format(done, n), lineOnly
	end

	local function runHuman()
		if humanBusy then
			humanCancel = true
			log("Stopping...")
			return
		end
		if busy then return end
		humanBusy, humanCancel, busy = true, false, true
		paint()
		local t0 = tick()
		spawnSafe(function()
			local ok, err = pcall(function()
				local detail = getDetail()
				local img = getImage(detail)
				if not img then return end
				if not needCanvas() then return end

				log("HUMAN: planning strokes...")
				task.wait(0.05)
				local specs, _, info, reason = fit(img, detail, skipWhite, detail <= 0,
					{ human = true, cap = CAPS[capIdx].n })
				if not specs then
					log("Fail: " .. tostring(reason) .. " (try Skip white: OFF)")
					return
				end
				local items = orderHuman(specs)
				local prep = tick() - t0
				local drawT = math.max(12, TOTALS[timeIdx] - prep - 1.5)
				local times = buildTimes(items, drawT)
				log(("HUMAN: %d strokes | grid %dx%d | prep %.0fs | drawing for %.0fs ..."):format(
					#items, info.cols, info.rows, prep, drawT))

				local okD, why, lineOnly = humanDraw(items, times, function(d, n, now)
					log(("HUMAN %d%%  (%d/%d strokes)  %ds / %ds%s"):format(
						math.floor(d * 100 / math.max(1, n)), d, n, math.floor(now), math.floor(drawT),
						"  [press STOP to cancel]"))
				end)
				log(("HUMAN %s | %s | shape=%s | total %.0fs"):format(okD and "done" or "ended",
					tostring(why), lineOnly and "LINE" or "CURVY", tick() - t0))
			end)
			humanBusy, humanCancel, busy = false, false, false
			paint()
			if not ok then error(err, 0) end
		end)
	end

	humanBtn.MouseButton1Click:Connect(runHuman)
end

print(("[DMP] v%s | canvas %dx%d | live=%s | instance=%s | remote=%s | codec=%s | ctrl=%s | packer=%s | limits=%d"):format(
	VERSION, CANVAS.w, CANVAS.h, tostring(live ~= nil), tostring(inst ~= nil), tostring(draft ~= nil),
	tostring(codec ~= nil), tostring(ctrl ~= nil), tostring(packer.name), (limits())))
if codec then print("[DMP] codec fns: " .. table.concat(listFns(codec), " ")) end
