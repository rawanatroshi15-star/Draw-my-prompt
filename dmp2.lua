--=========================================================
-- DMP v6.6 + Brush Reveal PRO
-- تشغيل بملف واحد: يدمج فرشاة الخط/التلوين مع DMP v6.5
-- كشف مرجعي محلي فقط | ماوس + لمس بإصبع واحد
--=========================================================

local SOURCE_URL = "https://raw.githubusercontent.com/rawanatroshi15-star/Draw-my-prompt/refs/heads/main/dmp2.lua"

local okFetch, source = pcall(function()
	return game:HttpGet(SOURCE_URL)
end)

if not okFetch or type(source) ~= "string" or #source < 20000 then
	error("[DMP PRO] تعذّر تحميل DMP v6.5 من الرابط: " .. tostring(source))
end

source = source:gsub("\r\n", "\n")

-- لا نعدّل أو نشغّل نسخة مختلفة عن النسخة التي صُممت لها الإضافة
if not source:find('local VERSION = "6.5"', 1, true) then
	error("[DMP PRO] الرابط لا يحتوي على DMP v6.5 المتوقعة. أرسل النسخة الجديدة لتحديث الدمج.")
end

local BRUSH_ADDON = [====[
--=========================================================
-- 12) Brush Reveal PRO | خط + تلوين | ماوس + لمس
-- مرجع محلي فقط: لا Remotes ولا VirtualInput ولا رسم تلقائي
--=========================================================
do
	local mobile = UIS.TouchEnabled and not UIS.MouseEnabled

	local BRUSH = {
		enabled = false,
		mode = "color", -- color | line
		size = 26,      -- قطر الفرشاة بوحدات لوحة اللعبة
		maxCols = mobile and 112 or 144,
		maxTiles = mobile and 8500 or 14000,
	}

	local revealHost = new("Frame")
	revealHost.Name = "BrushRevealPRO"
	revealHost.BackgroundTransparency = 1
	revealHost.BorderSizePixel = 0
	revealHost.ClipsDescendants = true
	revealHost.Active = false
	revealHost.ZIndex = 5
	revealHost.Visible = false
	revealHost.Parent = overlay

	local colorHost = new("Frame")
	colorHost.Name = "ColorReveal"
	colorHost.BackgroundTransparency = 1
	colorHost.BorderSizePixel = 0
	colorHost.Size = UDim2.fromScale(1, 1)
	colorHost.Active = false
	colorHost.ZIndex = 1
	colorHost.Parent = revealHost

	local lineHost = new("Frame")
	lineHost.Name = "LineReveal"
	lineHost.BackgroundTransparency = 1
	lineHost.BorderSizePixel = 0
	lineHost.Size = UDim2.fromScale(1, 1)
	lineHost.Active = false
	lineHost.ZIndex = 2
	lineHost.Parent = revealHost

	-- الشبكة تبقى فوق طبقات الكشف
	gridHost.ZIndex = 6

	local data = nil
	local seen = { color = {}, line = {} }
	local counts = { color = 0, line = 0 }
	local tileCount = 0
	local capWarned = false
	local active = nil

	local watchedImg, watchedCells, watchedRegion
	local statusText = tr(
		"فعّل الفرشاة ثم ارسم فوق اللوحة",
		"Enable the brush, then draw over the canvas"
	)

	local function updateStatus()
		if not data then
			statusText = tr(
				"حمّل الصورة وانتظر اكتمال التحليل",
				"Load an image and wait for analysis"
			)
			return
		end

		local modeName = (BRUSH.mode == "line")
			and tr("خط", "LINE")
			or tr("تلوين", "COLOR")

		statusText = string.format(
			"%s | %dx%d | لون %d • خط %d | %d/%d",
			modeName,
			data.cols,
			data.rows,
			counts.color,
			counts.line,
			tileCount,
			BRUSH.maxTiles
		)
	end

	local function clearTiles()
		for _, c in ipairs(colorHost:GetChildren()) do
			c:Destroy()
		end
		for _, c in ipairs(lineHost:GetChildren()) do
			c:Destroy()
		end

		seen = { color = {}, line = {} }
		counts = { color = 0, line = 0 }
		tileCount = 0
		capWarned = false
	end

	local function syncHost()
		local r = A.region or { 0, 0, 1, 1 }

		revealHost.Position = UDim2.fromScale(r[1], r[2])
		revealHost.Size = UDim2.fromScale(r[3], r[4])
		revealHost.Visible =
			BRUSH.enabled
			and shown
			and view == 1
			and A.cells ~= nil
	end

	-- تغيير الصورة أو الدقة أو المنطقة يلغي الكشف القديم
	local function invalidateIfNeeded()
		if watchedImg == A.img
			and watchedCells == A.cells
			and watchedRegion == A.region then
			return false
		end

		watchedImg = A.img
		watchedCells = A.cells
		watchedRegion = A.region

		data = nil
		clearTiles()
		syncHost()
		updateStatus()
		return true
	end

	local function luma(c)
		if c.blank then return 255 end
		return 0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3]
	end

	local function contrast(a, b)
		local lightDiff = math.abs(luma(a) - luma(b))
		local colorDiff = (
			math.abs(a[1] - b[1])
			+ math.abs(a[2] - b[2])
			+ math.abs(a[3] - b[3])
		) / 3

		-- يلتقط اختلاف اللون حتى عندما يكون السطوع متقاربًا
		return math.max(lightDiff, colorDiff * 0.85)
	end

	-- شبكة محدودة الحجم حتى يبقى الأداء جيدًا عند Detail العالي
	local function buildData()
		if not (A.cells and A.cols and A.rows) then
			return false
		end

		local src = A.cells
		local srcCols, srcRows = A.cols, A.rows

		if srcCols < 1 or srcRows < 1 then
			return false
		end

		local scale = math.min(
			1,
			BRUSH.maxCols / srcCols,
			math.sqrt(BRUSH.maxTiles / (srcCols * srcRows))
		)

		local cols = math.max(
			2,
			math.min(srcCols, math.floor(srcCols * scale + 0.5))
		)
		local rows = math.max(
			2,
			math.min(srcRows, math.floor(srcRows * scale + 0.5))
		)

		while cols * rows > BRUSH.maxTiles and cols > 8 do
			cols = cols - 1
			rows = math.max(
				2,
				math.floor(srcRows * cols / srcCols + 0.5)
			)
		end

		local cells = {}

		for gy = 0, rows - 1 do
			local outRow = {}
			cells[gy] = outRow

			local sy0 = math.floor(gy * srcRows / rows)
			local sy1 = math.min(
				srcRows - 1,
				math.max(
					sy0,
					math.floor((gy + 1) * srcRows / rows) - 1
				)
			)

			for gx = 0, cols - 1 do
				local sx0 = math.floor(gx * srcCols / cols)
				local sx1 = math.min(
					srcCols - 1,
					math.max(
						sx0,
						math.floor((gx + 1) * srcCols / cols) - 1
					)
				)

				local sr, sg, sb = 0, 0, 0
				local n, blanks = 0, 0

				for sy = sy0, sy1 do
					local srcRow = src[sy]

					for sx = sx0, sx1 do
						local c = srcRow and srcRow[sx]

						if c then
							sr = sr + c[1]
							sg = sg + c[2]
							sb = sb + c[3]
							n = n + 1

							if c.blank then
								blanks = blanks + 1
							end
						end
					end
				end

				n = math.max(1, n)

				outRow[gx] = {
					sr / n,
					sg / n,
					sb / n,
					blank = blanks == n,
				}
			end
		end

		-- حدود مشتقة من اختلاف السطوع واللون
		local edges = {}

		for gy = 0, rows - 1 do
			local edgeRow = {}
			edges[gy] = edgeRow

			for gx = 0, cols - 1 do
				local c = cells[gy][gx]
				local strength = 0

				if gx + 1 < cols then
					strength = math.max(
						strength,
						contrast(c, cells[gy][gx + 1])
					)
				end

				if gy + 1 < rows then
					strength = math.max(
						strength,
						contrast(c, cells[gy + 1][gx])
					)
				end

				local threshold = 28

				edgeRow[gx] = (strength > threshold)
					and math.clamp(
						0.35 + (strength - threshold) / 55,
						0.35,
						1
					)
					or 0
			end
		end

		data = {
			cols = cols,
			rows = rows,
			cells = cells,
			edges = edges,
		}

		updateStatus()
		return true
	end

	local function ensureData()
		invalidateIfNeeded()

		if data then
			return true
		end

		return buildData()
	end

	local function brushRadii()
		local r = A.region or { 0, 0, 1, 1 }

		local rx = BRUSH.size * 0.5 * data.cols
			/ math.max(1, CANVAS.w * r[3])

		local ry = BRUSH.size * 0.5 * data.rows
			/ math.max(1, CANVAS.h * r[4])

		return math.max(0.60, rx), math.max(0.60, ry)
	end

	local function stamp(gx, gy, rx, ry)
		local cols, rows = data.cols, data.rows
		local mode = BRUSH.mode
		local modeSeen = seen[mode]

		local minX = math.max(0, math.floor(gx - rx - 0.5))
		local maxX = math.min(cols - 1, math.ceil(gx + rx - 0.5))
		local minY = math.max(0, math.floor(gy - ry - 0.5))
		local maxY = math.min(rows - 1, math.ceil(gy + ry - 0.5))

		for cy = minY, maxY do
			for cx = minX, maxX do
				local nx = (cx + 0.5 - gx) / rx
				local ny = (cy + 0.5 - gy) / ry

				if nx * nx + ny * ny <= 1 then
					local key = cy * cols + cx

					if not modeSeen[key] then
						modeSeen[key] = true

						local edge = data.edges[cy][cx]
						local shouldDraw =
							mode == "color" or edge > 0

						if shouldDraw then
							if tileCount >= BRUSH.maxTiles then
								if not capWarned then
									capWarned = true

									log(tr(
										"وصل الكشف إلى حد الأداء. استخدم «مسح» أو قلّل Detail.",
										"Reveal performance limit reached. Clear it or lower Detail."
									))
								end

								return
							end

							local c = data.cells[cy][cx]
							local color, transparency

							if mode == "line" then
								-- لون الحد مشتق من الصورة مع تغميق الفاتح
								local shade = (luma(c) > 85)
									and 0.28
									or 0.75

								color = Color3.new(
									math.clamp(c[1] / 255 * shade, 0, 1),
									math.clamp(c[2] / 255 * shade, 0, 1),
									math.clamp(c[3] / 255 * shade, 0, 1)
								)

								transparency = 0.12 * (1 - edge)
							else
								color = Color3.new(
									math.clamp(c[1] / 255, 0, 1),
									math.clamp(c[2] / 255, 0, 1),
									math.clamp(c[3] / 255, 0, 1)
								)

								transparency = 0
							end

							local tile = new("Frame")
							tile.Name = "R"
							tile.BorderSizePixel = 0
							tile.Active = false
							tile.BackgroundColor3 = color
							tile.BackgroundTransparency = transparency
							tile.Position = UDim2.new(
								cx / cols,
								0,
								cy / rows,
								0
							)

							-- بكسل إضافي يمنع الشقوق بين الخلايا
							tile.Size = UDim2.new(
								1 / cols,
								1,
								1 / rows,
								1
							)

							tile.ZIndex = 1
							tile.Parent = (mode == "line")
								and lineHost
								or colorHost

							counts[mode] = counts[mode] + 1
							tileCount = tileCount + 1
						end
					end
				end
			end
		end
	end

	local function paintAt(x, y, strokeState)
		if not (
			BRUSH.enabled
			and locked
			and shown
			and view == 1
		) then
			return
		end

		if not ensureData() then
			return
		end

		-- لا نوصل مسارًا من شبكة قديمة بشبكة جديدة
		if strokeState.data ~= data then
			strokeState.data = data
			strokeState.last = nil
		end

		syncHost()

		local pos = overlay.AbsolutePosition
		local size = overlay.AbsoluteSize

		if size.X <= 0 or size.Y <= 0 then
			return
		end

		local r = A.region or { 0, 0, 1, 1 }

		local u = (
			(x - pos.X) / size.X - r[1]
		) / r[3]

		local v = (
			(y - pos.Y) / size.Y - r[2]
		) / r[4]

		if u < 0 or u >= 1 or v < 0 or v >= 1 then
			strokeState.last = nil
			return
		end

		local point = {
			x = u * data.cols,
			y = v * data.rows,
		}

		local rx, ry = brushRadii()
		local last = strokeState.last

		if last then
			-- تعبئة المسار بين الحدث السابق والحالي
			local stepX = math.max(0.35, rx * 0.45)
			local stepY = math.max(0.35, ry * 0.45)

			local steps = math.ceil(math.max(
				math.abs(point.x - last.x) / stepX,
				math.abs(point.y - last.y) / stepY
			))

			steps = math.clamp(steps, 1, 240)

			for i = 1, steps do
				local t = i / steps

				stamp(
					last.x + (point.x - last.x) * t,
					last.y + (point.y - last.y) * t,
					rx,
					ry
				)
			end
		else
			stamp(point.x, point.y, rx, ry)
		end

		strokeState.last = point
	end

	local function insideObject(obj, x, y)
		if not obj or not obj.Visible then
			return false
		end

		local ok, result = pcall(function()
			local p, s = obj.AbsolutePosition, obj.AbsoluteSize

			return x >= p.X
				and x < p.X + s.X
				and y >= p.Y
				and y < p.Y + s.Y
		end)

		return ok and result
	end

	-- لا نعتمد على overlay.InputBegan لأن الإطار المقفل يمرر اللمس للعبة
	track(UIS.InputBegan:Connect(function(input)
		if not (
			BRUSH.enabled
			and locked
			and shown
			and alive
		) then
			return
		end

		if drag or active then
			return
		end

		local kind = input.UserInputType

		if kind ~= Enum.UserInputType.MouseButton1
			and kind ~= Enum.UserInputType.Touch then
			return
		end

		local x, y = input.Position.X, input.Position.Y

		-- أزرار لوحة التحكم لا تبدأ كشفًا
		if insideObject(main, x, y) then
			return
		end

		if not insideObject(overlay, x, y) then
			return
		end

		active = {
			kind = (kind == Enum.UserInputType.Touch)
				and "touch"
				or "mouse",
			input = input,
			last = nil,
			data = nil,
		}

		paintAt(x, y, active)
	end))

	track(UIS.InputChanged:Connect(function(input)
		if not active then
			return
		end

		if not (BRUSH.enabled and locked and shown) or drag then
			active = nil
			return
		end

		if active.kind == "touch" then
			-- إصبع واحد فقط؛ بقية اللمسات تُتجاهل
			if input ~= active.input then
				return
			end
		else
			if input.UserInputType ~= Enum.UserInputType.MouseMovement then
				return
			end

			if not UIS:IsMouseButtonPressed(
				Enum.UserInputType.MouseButton1
			) then
				active = nil
				updateStatus()
				repaintAll()
				return
			end
		end

		paintAt(
			input.Position.X,
			input.Position.Y,
			active
		)
	end))

	track(UIS.InputEnded:Connect(function(input)
		if not active then
			return
		end

		local finished =
			(
				active.kind == "touch"
				and input == active.input
			)
			or (
				active.kind == "mouse"
				and input.UserInputType
					== Enum.UserInputType.MouseButton1
			)

		if finished then
			active = nil
			updateStatus()
			repaintAll()
		end
	end))

	local function presentImage()
		if view ~= 1 then
			view = 1

			spawnSafe(function()
				refreshLayers()
				applyView()
				repaintAll()
			end)
		else
			applyView()
		end

		syncHost()
		repaintAll()
	end

	--=====================================================
	-- أزرار الفرشاة داخل لوحة DMP
	--=====================================================
	local br1 = makeRow({ 1.15, 0.9, 0.75 }, 30)

	br1.btn(function()
		return tr("كشف الفرشاة: ", "Reveal brush: ")
			.. (
				BRUSH.enabled
				and tr("يعمل", "ON")
				or tr("متوقف", "OFF")
			)
	end, function()
		BRUSH.enabled = not BRUSH.enabled
		active = nil

		if BRUSH.enabled then
			presentImage()

			log(tr(
				"اضغط واسحب داخل اللوحة. اللمس بإصبع واحد مدعوم.",
				"Press and drag inside the canvas. Single-finger touch is supported."
			))
		else
			syncHost()
			repaintAll()
		end
	end, Color3.fromRGB(145, 65, 125))

	br1.btn(function()
		return (BRUSH.mode == "line")
			and tr("النوع: خط", "Mode: LINE")
			or tr("النوع: تلوين", "Mode: COLOR")
	end, function()
		BRUSH.mode = (BRUSH.mode == "color")
			and "line"
			or "color"

		BRUSH.enabled = true
		active = nil

		-- لا نمسح النوع الآخر: يمكن كشف الخط ثم التلوين فوقه
		updateStatus()
		presentImage()
	end, Color3.fromRGB(65, 95, 145))

	br1.btn(function()
		return tr("مسح", "Clear")
	end, function()
		active = nil
		clearTiles()
		updateStatus()
		repaintAll()
	end, Color3.fromRGB(105, 75, 80))

	local br2 = makeRow({ 0.55, 1.5, 0.55 }, 28)

	br2.btn("−", function()
		BRUSH.size = math.clamp(BRUSH.size - 4, 6, 120)
		repaintAll()
	end)

	br2.lbl(function()
		return tr("حجم الفرشاة: ", "Brush size: ")
			.. BRUSH.size
	end)

	br2.btn("+", function()
		BRUSH.size = math.clamp(BRUSH.size + 4, 6, 120)
		repaintAll()
	end)

	local br3 = makeRow({ 1 }, 25)

	br3.lbl(function()
		return statusText
	end, Color3.fromRGB(28, 32, 42))

	-- مزامنة الظهور وحذف البيانات القديمة بعد إعادة التحليل
	task.spawn(function()
		local statusClock = 0

		while alive do
			invalidateIfNeeded()
			syncHost()

			statusClock = statusClock + 0.20

			if active and statusClock >= 0.60 then
				statusClock = 0
				updateStatus()
				repaintAll()
			end

			task.wait(0.20)
		end
	end)

	updateStatus()
	syncHost()

	print("[DMP] Brush Reveal PRO ready | local overlay only | mouse + single-touch")
end
]====]

-- موضع الحقن: بعد إنشاء كل عناصر لوحة التحكم وقبل تشغيل DMP
local marker = "-- بدء\napplyOverlay()"
local injectionAt = source:find(marker, 1, true)

if not injectionAt then
	marker = "applyOverlay()\napplyView()\nrefreshStep()\nrepaintAll()"
	injectionAt = source:find(marker, 1, true)
end

if not injectionAt then
	error("[DMP PRO] لم أجد موضع الدمج الآمن داخل DMP v6.5.")
end

source =
	source:sub(1, injectionAt - 1)
	.. BRUSH_ADDON
	.. "\n\n"
	.. source:sub(injectionAt)

source = source:gsub(
	'local VERSION = "6.5"',
	'local VERSION = "6.6"',
	1
)

assert(loadstring, "[DMP PRO] loadstring غير متاح في هذا المنفّذ.")

local chunk, compileError = loadstring(
	source,
	"@DMP_v6.6_BrushPRO"
)

if not chunk then
	error("[DMP PRO] خطأ أثناء تركيب النسخة المدموجة: " .. tostring(compileError))
end

chunk()
