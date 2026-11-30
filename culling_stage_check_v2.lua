-- ============================================================
-- XÁC ĐỊNH MÀN BẰNG TÊN MÀN  (bản kiểm tra v2 - chỉ ĐỌC)
-- Không đặt / nâng / bán / TP / bắt đầu trận.  Chạy RIÊNG, đừng chạy cùng culling hub.
--
--   Kagoshima 1 = 10 wave            -> script win 10W
--   Kagoshima 2 = 15 wave            -> script win 15W
--   Kyoto 1     = 15 wave có modifier -> script win 15W-MOD (map 3)
--
-- v2 (MỚI): nút "QUÉT HẾT" liệt kê MỌI chữ trong game: giao diện, bảng trong map,
--   giá trị / thuộc tính, tên vật thể. Chạy xong bảng tự mở. Có nhớ cả chữ chỉ hiện
--   thoáng qua (banner đầu trận).
--   Màu:  XANH LÁ = đúng tên màn đã biết | CAM = có tên thuộc địa nhưng dạng lạ
--         XANH DƯƠNG = chữ liên quan      | TRẮNG = chữ khác | XÁM = đang ẨN / đã mất
--
-- Cách dùng: vào từng map, xem bảng. Dòng KẾT LUẬN màu xanh = nhận ra đúng.
-- Vào trận rồi bấm "QUÉT HẾT" (bảng tự quét lại sau 5 giây khi đổi sảnh <-> trận nếu đang mở).
-- Nếu sai / không đọc được: bấm "Chép hết" (hoặc "Sao chép") rồi dán gửi lại cho mình.
-- ============================================================
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")
local Lighting = game:GetService("Lighting")

if not game:IsLoaded() then game.Loaded:Wait() end

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

if _G.CullingStageCheckStop then pcall(_G.CullingStageCheckStop) end

-- ================= CẤU HÌNH =================
local CFG = {
	SCAN_TICK = 0.5,
	LOG_SHOW = 4,                                            -- số dòng nhật ký hiện trên bảng
	COLONIES = { "kagoshima", "kyoto", "sendai", "tokyo" },  -- giống danh sách trong culling hub
	HINTS = { "colony", "stage", "culling", "modifier", "map" }, -- chữ gợi ý có liên quan (ngoài tên thuộc địa)
	KNOWN_NAMES = { ColonyName = true, ColonyNum = true, CurrentColony = true, LivesLeft = true, Wave = true, ["Sóng"] = true },
	MAX_SHOW = 400,                                          -- số dòng tối đa hiện trên bảng Quét hết
	MAX_COPY = 1500,                                         -- số dòng tối đa khi Chép hết / in console
	MAX_SEEN = 200,                                          -- số chữ "đã từng thấy" được nhớ
}

-- tên màn (chữ thường, 1 dấu cách) -> script win
local STAGES = {
	["kagoshima 1"] = { plan = "w10",    tag = "10W",             desc = "10 WAVE",                     waves = 10, needMod = true  },
	["kagoshima 2"] = { plan = "w15",    tag = "15W",             desc = "15 WAVE (không modifier)",    waves = 15, needMod = false },
	["kyoto 1"]     = { plan = "w15mod", tag = "15W-MOD (map 3)", desc = "15 WAVE CÓ MODIFIER (map 3)", waves = 15, needMod = true  },
}

-- thứ tự nguồn trong bảng Quét hết (nhỏ = hiện trước, khi cùng mức liên quan)
local SRC_ORDER = {
	["UI"] = 1, ["TÊN"] = 2, ["ĐÃ THẤY"] = 3, ["MAP-UI"] = 4, ["MAP-TÊN"] = 5,
	["GIÁ TRỊ"] = 6, ["MAP-GIÁ TRỊ"] = 7, ["THUỘC TÍNH"] = 8, ["MAP-GỐC"] = 9, ["KHO-GỐC"] = 10,
}

local VALUE_CLASSES = {
	StringValue = true, IntValue = true, NumberValue = true, BoolValue = true, ObjectValue = true,
	Color3Value = true, Vector3Value = true, CFrameValue = true, BrickColorValue = true, RayValue = true,
}

local HUD_NAME = "CullingStageCheckGui"
-- bảng của chính script này và của các script khác: không đọc chữ trong đó (tránh tự đọc lại số mình vừa hiện)
local OWN_GUIS = { [HUD_NAME] = true, CullingAutoTestGui = true, SeqSkipMiniHud = true }

local C_WHITE = Color3.fromRGB(235, 235, 240)
local C_GREEN = Color3.fromRGB(110, 235, 140)
local C_RED = Color3.fromRGB(255, 110, 110)
local C_ORANGE = Color3.fromRGB(255, 190, 90)
local C_GREY = Color3.fromRGB(160, 165, 175)
local C_BLUE = Color3.fromRGB(115, 215, 255)

local active = true
local t0 = os.clock()

-- ================= ĐỌC CHỮ =================
local function isOwnGui(obj)
	local p = obj
	while p and p ~= playerGui do
		if OWN_GUIS[p.Name] then return true end
		p = p.Parent
	end
	return false
end

local function cleanText(t)
	if typeof(t) ~= "string" then return "" end
	local s = t:gsub("<[^<>]->", "")
	s = s:gsub("%s+", " ")
	s = s:gsub("^ ", ""):gsub(" $", "")
	return s
end

-- cắt chữ theo KÝ TỰ (không cắt giữa chữ có dấu) cho vừa bảng
local function clip(str, n)
	local len = utf8.len(str)
	if len and len > n then
		return str:sub(1, utf8.offset(str, n + 1) - 1) .. "..."
	end
	return str
end

local function isShown(obj)
	while obj and obj ~= playerGui do
		if obj:IsA("GuiObject") and not obj.Visible then return false end
		if obj:IsA("LayerCollector") and not obj.Enabled then return false end
		obj = obj.Parent
	end
	return true
end

local function isTextObj(o)
	local c = o.ClassName
	return c == "TextLabel" or c == "TextButton" or c == "TextBox"
end

local function hasAny(low, list)
	for _, w in ipairs(list) do
		if low:find(w, 1, true) then return w end
	end
	return nil
end

-- mức liên quan tới tên màn: 3 = có tên thuộc địa | 2 = nhãn quen thuộc của game | 1 = có chữ gợi ý | 0 = không
local function relevance(name, text)
	local lowT, lowN = text:lower(), name:lower()
	if hasAny(lowT, CFG.COLONIES) or hasAny(lowN, CFG.COLONIES) then return 3 end
	if CFG.KNOWN_NAMES[name] then return 2 end
	if hasAny(lowT, CFG.HINTS) or hasAny(lowN, CFG.HINTS) then return 1 end
	return 0
end

-- "Kagoshima  2" / "KAGOSHIMA 02" / "Kagoshima: 2" -> "kagoshima 2"
local function stageKey(text)
	local low = cleanText(text):lower()
	if low == "" or #low > 40 then return nil end
	for _, c in ipairs(CFG.COLONIES) do
		local n = low:match(c .. "%s*[:%-]?%s*(%d+)")
		if n then return c .. " " .. tostring(tonumber(n)) end
	end
	return nil
end

-- dạng lỏng hơn: "Kagoshima Colony 2", "Kagoshima #2", "Kagoshima - Stage 2"... (CHỈ để gợi ý, không dùng chọn script)
local function looseKey(text)
	local low = cleanText(text):lower()
	if low == "" or #low > 60 then return nil end
	for _, c in ipairs(CFG.COLONIES) do
		local a, b = low:find(c, 1, true)
		if a then
			local gap, n = low:sub(b + 1):match("^(%D*)(%d+)")
			if n and #gap <= 14 then return c .. " " .. tostring(tonumber(n)) end
		end
	end
	return nil
end

-- mọi nhãn có vẻ là tên màn: nhãn tên ColonyName, chữ dạng "<colony> <số>", hoặc dạng gần giống
local function collectStageCandidates()
	local list = {}
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Text ~= "" and not isOwnGui(obj) then
			local txt = cleanText(obj.Text)
			if txt ~= "" and #txt <= 40 then
				local named = (obj.Name == "ColonyName")
				local key = stageKey(txt)
				local loose = (not key) and looseKey(txt) or nil
				if named or key or loose then
					list[#list + 1] = { name = obj.Name, text = txt, key = key, loose = loose, named = named, visible = isShown(obj), obj = obj }
				end
			end
		end
	end
	return list
end

-- chọn tên màn: ưu tiên nhãn ĐANG HIỆN. note: nil | "nhiều" (nhiều tên màn khác nhau cùng hiện, trả thêm danh sách) | "ẩn" (chỉ thấy nhãn ẩn)
local function pickStage(list)
	local visible, hidden = {}, {}
	for _, c in ipairs(list) do
		if c.key then
			if c.visible then visible[#visible + 1] = c else hidden[#hidden + 1] = c end
		end
	end
	if #visible > 0 then
		local first = visible[1]
		for _, c in ipairs(visible) do
			if c.named then first = c; break end
		end
		local others, seenKeys = {}, { [first.key] = true }
		for _, c in ipairs(visible) do
			if not seenKeys[c.key] then seenKeys[c.key] = true; others[#others + 1] = c.key end
		end
		if #others > 0 then
			return first.key, first, "nhiều", first.key .. ", " .. table.concat(others, ", ")
		end
		return first.key, first, nil
	end
	if #hidden > 0 then
		local last = hidden[#hidden]
		return last.key, last, "ẩn"
	end
	return nil, nil, nil
end

-- cách đọc tên màn của culling hub v6 (detectStageInMatch), để so sánh
local function legacyHubStage()
	local stageRaw = nil
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Text ~= "" then
			local clean = obj.Text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
			if obj.Name == "ColonyName" and clean ~= "" then
				stageRaw = clean
			end
		end
	end
	if not stageRaw then
		for _, obj in ipairs(playerGui:GetDescendants()) do
			if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Text ~= "" then
				local clean = obj.Text:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
				local low = clean:lower()
				if low:match("^kagoshima%s*%d+$") or low:match("^kyoto%s*%d+$") or low:match("^sendai%s*%d+$") or low:match("^tokyo%s*%d+$") then
					stageRaw = clean
					break
				end
			end
		end
	end
	return stageRaw
end

-- gợi ý theo số wave (chỉ để tham khảo khi chưa đọc được tên): 15 wave -> "kagoshima 2 hoặc kyoto 1"
local function waveHint(total)
	if not total then return nil end
	local names = {}
	for k, s in pairs(STAGES) do
		if s.waves == total then names[#names + 1] = k end
	end
	table.sort(names)
	if #names == 0 then return nil end
	return table.concat(names, " hoặc ")
end

-- ----- đọc wave: y hệt culling hub v6 -----
local function normalizeWaveText(txt)
	local s = txt:gsub("<[^<>]->", ""):lower()
	return (s:gsub("sÓng", "wave"):gsub("sóng", "wave"):gsub("song", "wave"))
end

local function parseWaveText(txt, strictPairOnly)
	if typeof(txt) ~= "string" or txt == "" then return nil, nil end
	local s = normalizeWaveText(txt)

	local low = txt:lower()
	if low:find("waves") or low:find("reward") or low:find("beaten") then
		return nil, nil
	end

	local cur, total = s:match("wave%s*:?%s*(%d+)%s*/%s*(%d+)")
	if cur then return tonumber(cur), tonumber(total) end
	if strictPairOnly then return nil, nil end

	cur, total = s:match("(%d+)%s*/%s*(%d+)")
	if cur then return tonumber(cur), tonumber(total) end

	local single = s:match("wave%s*:?%s*(%d+)")
	if single then return tonumber(single), nil end
	return nil, nil
end

local function getCurrentWave()
	local best, bestCur, bestTotal, bestText = 0, nil, nil, nil
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Text ~= "" then
			local named = obj.Name == "Wave" or obj.Name == "Sóng"
			if (named or obj.Text:find("/", 1, true)) and not isOwnGui(obj) then
				local cur, total = parseWaveText(obj.Text, not named)
				if cur then
					local score = 1 + (total and 4 or 0) + (isShown(obj) and 2 or 0) + (named and 1 or 0)
					if score > best then
						best, bestCur, bestTotal, bestText = score, cur, total, obj.Text
					end
				end
			end
		end
	end
	return bestCur, bestTotal, bestText
end

-- ================= NHẬT KÝ =================
local log = {}
local function logEvent(msg)
	local line = string.format("+%.0fs %s", os.clock() - t0, msg)
	log[#log + 1] = line
	while #log > 60 do table.remove(log, 1) end
	print("[StageCheck] " .. line)
end

-- ================= GHI NHỚ CHỮ HIỆN THOÁNG QUA =================
-- nhãn nào có tên thuộc địa / chữ gợi ý / là nhãn quen thuộc thì nhớ lại, kể cả khi nó biến mất ngay sau đó
local seen, seenCount = {}, 0
local globalConns = {}

local function noteText(obj)
	if not active then return end
	local raw = obj.Text
	if typeof(raw) ~= "string" or raw == "" or #raw > 200 then return end
	local name = obj.Name
	local low = raw:lower()
	if not (CFG.KNOWN_NAMES[name] or hasAny(low, CFG.COLONIES) or hasAny(low, CFG.HINTS)) then return end
	if isOwnGui(obj) then return end
	local txt = cleanText(raw)
	if txt == "" then return end
	local id = name .. "|" .. txt
	local now = os.clock() - t0
	local e = seen[id]
	if e then
		e.n = e.n + 1
		e.last = now
		return
	end
	if seenCount >= CFG.MAX_SEEN then return end
	local path = ""
	pcall(function() path = obj:GetFullName() end)
	seen[id] = {
		src = "ĐÃ THẤY", name = name, text = txt, cls = obj.ClassName, visible = false, gone = true, path = path,
		rel = relevance(name, txt), key = stageKey(txt), loose = looseKey(txt), n = 1, first = now, last = now,
	}
	seenCount = seenCount + 1
	if hasAny(low, CFG.COLONIES) then logEvent("Bắt được chữ: " .. name .. " = " .. clip(txt, 26)) end
end

local function hook(obj)
	if not active or not isTextObj(obj) then return end
	if isOwnGui(obj) then return end
	pcall(noteText, obj)
	obj:GetPropertyChangedSignal("Text"):Connect(function() pcall(noteText, obj) end)
end

-- ================= QUÉT HẾT: gom mọi chữ =================
local function buildRows(deep)
	local rows, index, liveIds = {}, {}, {}

	local function add(src, obj, name, text, cls, visible)
		name, text = tostring(name), tostring(text)
		local id = src .. "|" .. name .. "|" .. text .. "|" .. tostring(visible)
		local e = index[id]
		if e then e.n = e.n + 1; return end
		local path = ""
		pcall(function() path = obj:GetFullName() end)
		e = {
			src = src, name = name, text = text, cls = cls, visible = visible, path = path, n = 1,
			rel = relevance(name, text), key = stageKey(text), loose = looseKey(text),
		}
		index[id] = e
		rows[#rows + 1] = e
		if src == "UI" then liveIds[name .. "|" .. text] = true end
	end

	-- 1) toàn bộ chữ trong giao diện của mình (PlayerGui), cả đang hiện lẫn đang ẩn
	pcall(function()
		for _, obj in ipairs(playerGui:GetDescendants()) do
			if not isOwnGui(obj) then
				if isTextObj(obj) then
					local txt = cleanText(obj.Text)
					if txt ~= "" then add("UI", obj, obj.Name, txt, obj.ClassName, isShown(obj)) end
				elseif hasAny(obj.Name:lower(), CFG.COLONIES) then
					local extra = ""
					if obj.ClassName == "ImageLabel" or obj.ClassName == "ImageButton" then extra = " " .. tostring(obj.Image) end
					add("TÊN", obj, obj.Name, "(" .. obj.ClassName .. ")" .. extra, obj.ClassName, isShown(obj))
				end
			end
		end
	end)

	if deep then
		local n = 0
		local function step()
			n = n + 1
			if n % 3000 == 0 then task.wait() end
		end

		local function visitValue(obj, tag, all)
			if VALUE_CLASSES[obj.ClassName] then
				local ok, v = pcall(function() return obj.Value end)
				local vs = ok and tostring(v) or "?"
				if all or relevance(obj.Name, vs) > 0 then add(tag, obj, obj.Name, vs, obj.ClassName, true) end
				return true
			end
			return false
		end

		-- 2) bảng chữ / giá trị / tên vật thể nằm trong map (workspace)
		pcall(function()
			for _, obj in ipairs(workspace:GetDescendants()) do
				step()
				if isTextObj(obj) then
					local txt = cleanText(obj.Text)
					if txt ~= "" then add("MAP-UI", obj, obj.Name, txt, obj.ClassName, isShown(obj)) end
				elseif not visitValue(obj, "MAP-GIÁ TRỊ", false) then
					if hasAny(obj.Name:lower(), CFG.COLONIES) then
						add("MAP-TÊN", obj, obj.Name, "(" .. obj.ClassName .. ")", obj.ClassName, true)
					end
				end
			end
		end)

		-- 3) giá trị / tên vật thể trong ReplicatedStorage
		pcall(function()
			for _, obj in ipairs(ReplicatedStorage:GetDescendants()) do
				step()
				if not visitValue(obj, "GIÁ TRỊ", false) then
					if hasAny(obj.Name:lower(), CFG.COLONIES) then
						add("TÊN", obj, obj.Name, "(" .. obj.ClassName .. ")", obj.ClassName, true)
					end
				end
			end
		end)

		-- 4) mọi giá trị gắn với người chơi (leaderstats, giá trị màn...) trừ PlayerGui
		pcall(function()
			for _, ch in ipairs(player:GetChildren()) do
				if ch ~= playerGui then
					visitValue(ch, "GIÁ TRỊ", true)
					for _, obj in ipairs(ch:GetDescendants()) do
						step()
						visitValue(obj, "GIÁ TRỊ", true)
					end
				end
			end
		end)

		-- 5) thuộc tính (Attribute) của các chỗ hay chứa thông tin màn
		pcall(function()
			local function attrs(inst, label)
				local ok, a = pcall(function() return inst:GetAttributes() end)
				if ok and type(a) == "table" then
					for k, v in pairs(a) do add("THUỘC TÍNH", inst, k, tostring(v), label or inst.ClassName, true) end
				end
			end
			attrs(workspace, "workspace")
			attrs(ReplicatedStorage, "ReplicatedStorage")
			attrs(player, "player")
			attrs(Lighting, "Lighting")
			if player.Character then attrs(player.Character, "Character") end
			for _, ch in ipairs(workspace:GetChildren()) do attrs(ch) end
			for _, ch in ipairs(ReplicatedStorage:GetChildren()) do attrs(ch) end
		end)

		-- 6) tên các vật thể ngoài cùng (hay thấy tên model của map ở đây)
		pcall(function()
			for _, ch in ipairs(workspace:GetChildren()) do
				local isChar = false
				pcall(function() isChar = Players:GetPlayerFromCharacter(ch) ~= nil end)
				if not isChar then
					add("MAP-GỐC", ch, ch.Name, "(" .. ch.ClassName .. ")", ch.ClassName, true)
				end
			end
			for _, ch in ipairs(ReplicatedStorage:GetChildren()) do
				add("KHO-GỐC", ch, ch.Name, "(" .. ch.ClassName .. ")", ch.ClassName, true)
			end
		end)
	end

	-- 7) chữ đã từng thấy nhưng giờ không còn (banner thoáng qua...)
	for _, e in pairs(seen) do
		if not liveIds[e.name .. "|" .. e.text] then
			rows[#rows + 1] = {
				src = e.src, name = e.name, text = e.text, cls = e.cls, visible = false, gone = true, path = e.path, n = e.n,
				rel = e.rel, key = e.key, loose = e.loose,
			}
		end
	end

	table.sort(rows, function(a, b)
		if a.rel ~= b.rel then return a.rel > b.rel end
		if a.visible ~= b.visible then return a.visible end
		local sa, sb = SRC_ORDER[a.src] or 99, SRC_ORDER[b.src] or 99
		if sa ~= sb then return sa < sb end
		if a.name ~= b.name then return a.name < b.name end
		if a.text ~= b.text then return a.text < b.text end
		return false
	end)
	return rows
end

local function rowText(e, full)
	local vis = e.gone and "đã mất" or (e.visible and "hiện" or "ẨN")
	local txt = "\"" .. (full and e.text or clip(e.text, 60)) .. "\""
	local extra = ""
	if e.key then
		extra = "  => " .. e.key .. (STAGES[e.key] and " (có script)" or " (chưa có script)")
	elseif e.loose then
		extra = "  ~ " .. e.loose .. " (dạng lạ)"
	end
	if e.n > 1 then extra = extra .. "  x" .. e.n end
	return string.format("[%s %s] %s = %s%s", e.src, vis, e.name, txt, extra)
end

local function rowColor(e)
	if e.key and STAGES[e.key] then return C_GREEN end
	if e.key or e.loose or e.rel >= 3 then return C_ORANGE end
	if e.rel >= 1 then return C_BLUE end
	return e.visible and C_WHITE or C_GREY
end

-- ================= BẢNG HIỂN THỊ =================
local function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	if parent then o.Parent = parent end
	return o
end

local sg = new("ScreenGui", { Name = HUD_NAME, ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 999999 })
pcall(function()
	if typeof(gethui) == "function" then
		local ok, h = pcall(gethui)
		if ok and typeof(h) == "Instance" then sg.Parent = h; return end
	end
	sg.Parent = playerGui or CoreGui
end)

local function lbl(parent, y, h, size, color, bold)
	return new("TextLabel", {
		Size = UDim2.new(1, -12, 0, h), Position = UDim2.fromOffset(6, y), BackgroundTransparency = 1,
		Font = bold and Enum.Font.SourceSansBold or Enum.Font.SourceSans, TextSize = size, TextColor3 = color,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, Text = "",
	}, parent)
end

local function btn(parent, text, x, y, w, color)
	return new("TextButton", {
		Size = UDim2.fromOffset(w, 20), Position = UDim2.fromOffset(x, y), BackgroundColor3 = color, BorderSizePixel = 0,
		Font = Enum.Font.SourceSansBold, TextSize = 12, TextColor3 = Color3.new(1, 1, 1), Text = text,
	}, parent)
end

-- ---------- bảng chính ----------
local box = new("Frame", {
	Size = UDim2.fromOffset(360, 288), Position = UDim2.fromOffset(18, 60),
	BackgroundColor3 = Color3.fromRGB(22, 24, 30), BorderColor3 = Color3.fromRGB(90, 160, 255),
	Active = true, Draggable = true,
}, sg)

local titleLbl = lbl(box, 3, 20, 13, C_BLUE, true)
titleLbl.Size = UDim2.new(1, -56, 0, 20)
titleLbl.Text = "XÁC ĐỊNH MÀN (bản kiểm tra v2)"
local closeBtn = new("TextButton", {
	Size = UDim2.fromOffset(42, 20), Position = UDim2.new(1, -46, 0, 3), BackgroundColor3 = Color3.fromRGB(185, 55, 65), BorderSizePixel = 0,
	Font = Enum.Font.SourceSansBold, TextSize = 11, TextColor3 = Color3.new(1, 1, 1), Text = "Tắt",
}, box)

local posLbl = lbl(box, 25, 18, 13, C_GREY, false)
local scanAllBtn = btn(box, "QUÉT HẾT", 6, 44, 82, Color3.fromRGB(50, 130, 90))
local detailBtn = btn(box, "Chi tiết", 94, 44, 82, Color3.fromRGB(60, 95, 160))
local copyBtn = btn(box, "Sao chép", 182, 44, 82, Color3.fromRGB(60, 95, 160))
local modBtn = btn(box, "Modifier", 270, 44, 82, Color3.fromRGB(150, 110, 40))

local stageLbl = lbl(box, 68, 30, 13, C_WHITE, true)
local planLbl = lbl(box, 100, 18, 13, C_WHITE, false)
local waveLbl = lbl(box, 120, 30, 13, C_WHITE, false)
local hubLbl = lbl(box, 152, 18, 12, C_GREY, false)
local verdictLbl = lbl(box, 172, 50, 13, C_WHITE, true)
local logLbl = lbl(box, 226, 58, 11, C_GREY, false)

-- ---------- bảng QUÉT HẾT (mở bên phải, kéo đi được) ----------
local listBox = new("Frame", {
	Size = UDim2.fromOffset(350, 330), Position = UDim2.new(1, -368, 0, 60),
	BackgroundColor3 = Color3.fromRGB(22, 24, 30), BorderColor3 = Color3.fromRGB(110, 235, 140),
	Active = true, Draggable = true, Visible = false,
}, sg)

local listTitle = lbl(listBox, 3, 18, 13, C_GREEN, true)
listTitle.Text = "QUÉT HẾT"
local rescanBtn = btn(listBox, "Quét lại", 6, 24, 80, Color3.fromRGB(50, 130, 90))
local copyAllBtn = btn(listBox, "Chép hết", 90, 24, 80, Color3.fromRGB(60, 95, 160))
local filterBtn = btn(listBox, "Lọc: Tất cả", 174, 24, 100, Color3.fromRGB(150, 110, 40))
local listCloseBtn = btn(listBox, "Đóng", 278, 24, 66, Color3.fromRGB(185, 55, 65))
local legendLbl = lbl(listBox, 47, 26, 11, C_GREY, false)
legendLbl.Text = "xanh lá = đúng tên màn | cam = có tên thuộc địa / dạng lạ | xanh dương = liên quan | xám = ẨN, đã mất"

local listScroll = new("ScrollingFrame", {
	Size = UDim2.new(1, -12, 0, 250), Position = UDim2.fromOffset(6, 76), BackgroundTransparency = 1, BorderSizePixel = 0,
	ScrollBarThickness = 6, CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
}, listBox)
new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, listScroll)

local function stop()
	active = false
	for _, c in ipairs(globalConns) do pcall(function() c:Disconnect() end) end
	if sg then sg:Destroy() end
end
_G.CullingStageCheckStop = stop
closeBtn.MouseButton1Click:Connect(stop)
listCloseBtn.MouseButton1Click:Connect(function() listBox.Visible = false end)

local lastSummary = ""
local lastRows = {}
local scanning = false
local filterMode = 1
local FILTERS = { "Tất cả", "Đang hiện", "Liên quan" }

-- ================= HIỆN KẾT QUẢ QUÉT HẾT =================
local function passFilter(e)
	if filterMode == 2 then return e.visible end
	if filterMode == 3 then return e.rel >= 1 or e.key ~= nil or e.loose ~= nil end
	return true
end

local function render()
	for _, ch in ipairs(listScroll:GetChildren()) do
		if ch:IsA("TextLabel") then ch:Destroy() end
	end
	local relCount, shown = 0, 0
	for _, e in ipairs(lastRows) do
		if e.rel >= 1 or e.key or e.loose then relCount = relCount + 1 end
	end
	for _, e in ipairs(lastRows) do
		if passFilter(e) then
			shown = shown + 1
			if shown <= CFG.MAX_SHOW then
				new("TextLabel", {
					Size = UDim2.new(1, -10, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1,
					Font = Enum.Font.SourceSans, TextSize = 12, TextColor3 = rowColor(e),
					TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true,
					Text = rowText(e, false), LayoutOrder = shown,
				}, listScroll)
			end
		end
	end
	listTitle.Text = string.format("QUÉT HẾT: %d dòng (liên quan: %d) | đang xem %d", #lastRows, relCount, math.min(shown, CFG.MAX_SHOW))
	filterBtn.Text = "Lọc: " .. FILTERS[filterMode]
end

local function runScan(printConsole)
	if scanning then return end
	scanning = true
	listBox.Visible = true
	listTitle.Text = "QUÉT HẾT: đang quét..."
	local ok, rows = pcall(buildRows, true)
	scanning = false
	if not ok then
		warn("[StageCheck] quét lỗi: " .. tostring(rows))
		logEvent("Quét lỗi: " .. clip(tostring(rows), 40))
		listTitle.Text = "QUÉT HẾT: lỗi (xem console)"
		return
	end
	lastRows = rows
	render()
	if printConsole then
		print(string.format("[StageCheck] ============ QUÉT HẾT: %d dòng ============", #rows))
		for i, e in ipairs(rows) do
			if i > CFG.MAX_COPY then
				print(string.format("[StageCheck] ... còn %d dòng nữa, đã cắt bớt", #rows - CFG.MAX_COPY))
				break
			end
			print(string.format("[StageCheck] %d) %s | %s", i, rowText(e, true), e.path))
		end
		print("[StageCheck] ==========================================")
	end
	logEvent(string.format("Quét hết: %d dòng", #rows))
end

local function copyText(text)
	local done = false
	pcall(function()
		if typeof(setclipboard) == "function" then setclipboard(text); done = true
		elseif typeof(toclipboard) == "function" then toclipboard(text); done = true end
	end)
	return done
end

local function copyAll()
	local lines = {
		string.format("[StageCheck-QUETHET] PlaceId=%s | GameId=%s", tostring(game.PlaceId), tostring(game.GameId)),
		lastSummary,
	}
	for i, e in ipairs(lastRows) do
		if i > CFG.MAX_COPY then break end
		lines[#lines + 1] = string.format("%d) %s | %s", i, rowText(e, true), e.path)
	end
	local done = copyText(table.concat(lines, "\n"))
	if done then
		logEvent(string.format("Đã chép %d dòng vào clipboard", #lines))
	else
		logEvent("Executor không có setclipboard: xem console (F9)")
		for _, l in ipairs(lines) do print("[StageCheck] " .. l) end
	end
end

rescanBtn.MouseButton1Click:Connect(function() runScan(true) end)
scanAllBtn.MouseButton1Click:Connect(function() runScan(true) end)
copyAllBtn.MouseButton1Click:Connect(copyAll)
filterBtn.MouseButton1Click:Connect(function()
	filterMode = filterMode % #FILTERS + 1
	render()
end)

-- ================= CHI TIẾT (in ra console) =================
local function dump()
	print("[StageCheck] ================ CHI TIẾT ================")
	print("[StageCheck] Vị trí: " .. (workspace:FindFirstChild("CullingGamesTeleporters") ~= nil and "SẢNH" or "TRONG TRẬN"))
	local list = collectStageCandidates()
	print(string.format("[StageCheck] Nhãn có vẻ là tên màn: %d", #list))
	for i, c in ipairs(list) do
		local path = ""
		pcall(function() path = c.obj:GetFullName() end)
		print(string.format("[StageCheck]  %d) name=%s | text=%q | key=%s | gan_giong=%s | %s | %s", i, c.name, c.text, tostring(c.key), tostring(c.loose), c.visible and "hiện" or "ẨN", path))
	end
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Text ~= "" and not isOwnGui(obj) then
			local n = obj.Name
			if n == "ColonyNum" or n == "CurrentColony" or n == "LivesLeft" or n == "Wave" or n == "Sóng" then
				print(string.format("[StageCheck]  (liên quan) %s = %q | %s", n, cleanText(obj.Text), isShown(obj) and "hiện" or "ẨN"))
			end
		end
	end
	local cur, total, wtext = getCurrentWave()
	print(string.format("[StageCheck] Wave đọc được: cur=%s total=%s (chữ: %s)", tostring(cur), tostring(total), tostring(wtext)))
	print("[StageCheck] Hub v6 sẽ đọc tên màn: " .. tostring(legacyHubStage()))
	print("[StageCheck] ---- nhật ký ----")
	for _, l in ipairs(log) do print("[StageCheck]  " .. l) end
	print("[StageCheck] ==========================================")
end
detailBtn.MouseButton1Click:Connect(dump)

-- chép 1 dòng tóm tắt vào clipboard để dán gửi cho mình
copyBtn.MouseButton1Click:Connect(function()
	local done = copyText(lastSummary)
	print(lastSummary)
	logEvent(done and "Đã chép tóm tắt vào clipboard" or "Executor không có setclipboard: tóm tắt đã in ra console")
end)

-- gửi modifier thủ công (giống hub) để màn cần modifier hiện số wave -> đối chiếu được
modBtn.MouseButton1Click:Connect(function()
	local ok, sent = pcall(function()
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local cg = remotes and remotes:FindFirstChild("CullingGames")
		local cm = cg and cg:FindFirstChild("ChooseModifiers")
		if not cm then return false end
		cm:FireServer(1, false)
		return true
	end)
	logEvent((ok and sent) and "Đã gửi ChooseModifiers(1, false)" or "Gửi modifier không được (không thấy remote)")
end)

-- ================= VÒNG QUÉT =================
local last = { key = nil, hasWave = false, total = nil, atLobby = nil, note = false, waveOk = nil, hint = nil }

local function describe(c)
	return string.format("%s [%s, %s]", clip(c.text, 40), c.name, c.visible and "hiện" or "ẨN")
end

local function update()
	local atLobby = workspace:FindFirstChild("CullingGamesTeleporters") ~= nil
	local list = collectStageCandidates()
	local key, cand, note, multiKeys = pickStage(list)
	local cur, total = getCurrentWave()
	local legacy = legacyHubStage()
	local info = key and STAGES[key] or nil

	-- chữ gần giống tên màn (khi chưa có tên đúng dạng): ưu tiên cái đang hiện
	local hintCand = nil
	if not key then
		for _, c in ipairs(list) do
			if c.visible then hintCand = c; break end
		end
		hintCand = hintCand or list[1]
	end
	local hintTxt = hintCand and hintCand.text or nil
	local wHint = (not key) and waveHint(total) or nil

	-- nhật ký thay đổi
	if atLobby ~= last.atLobby then
		logEvent(atLobby and "Đang ở SẢNH" or "Đang TRONG TRẬN")
		local firstTime = (last.atLobby == nil)
		last.atLobby = atLobby
		if not firstTime then
			-- đổi sảnh <-> trận: 5 giây sau tự quét lại (nếu bảng Quét hết đang mở)
			task.delay(5, function()
				if active and listBox.Visible then runScan(false) end
			end)
		end
	end
	if key ~= last.key then
		if key then
			logEvent("Thấy màn: " .. describe(cand) .. (info and (" -> " .. info.plan) or " -> (chưa có script)"))
		else
			logEvent("Không còn thấy tên màn")
		end
		last.key = key
	end
	if hintTxt ~= last.hint then
		if hintTxt then logEvent("Chữ gần giống tên màn: " .. describe(hintCand)) end
		last.hint = hintTxt
	end
	local hasWave = total ~= nil
	if hasWave ~= last.hasWave or total ~= last.total then
		if hasWave then
			logEvent(string.format("Thấy wave %s/%d", cur and tostring(cur) or "?", total))
		else
			logEvent("Wave biến mất")
		end
		last.hasWave, last.total = hasWave, total
	end

	-- dòng 1-2
	posLbl.Text = "Vị trí: " .. (atLobby and "SẢNH" or "TRONG TRẬN")

	-- tên màn
	if cand then
		stageLbl.Text = "Màn đọc được: " .. describe(cand)
		stageLbl.TextColor3 = (note == nil) and C_WHITE or C_ORANGE
	elseif hintCand then
		stageLbl.Text = "Màn đọc được: (chưa) | chữ gần giống: " .. describe(hintCand)
		stageLbl.TextColor3 = C_ORANGE
	else
		stageLbl.Text = "Màn đọc được: (chưa thấy) - bấm QUÉT HẾT"
		stageLbl.TextColor3 = C_ORANGE
	end

	-- script sẽ dùng
	if info then
		planLbl.Text = "=> Script: " .. info.tag .. " = " .. info.desc
		planLbl.TextColor3 = C_GREEN
	elseif key then
		planLbl.Text = "=> Màn " .. key .. ": chưa có script win"
		planLbl.TextColor3 = C_ORANGE
	else
		planLbl.Text = "=> Chưa xác định được màn"
		planLbl.TextColor3 = C_ORANGE
	end

	-- đối chiếu wave
	local waveOk = nil
	if total then
		if info then
			waveOk = (total == info.waves)
			waveLbl.Text = string.format("Wave đọc được: %s/%d -> %s", cur and tostring(cur) or "?", total,
				waveOk and "KHỚP tên màn" or string.format("LỆCH (tên màn nói %d wave)", info.waves))
			waveLbl.TextColor3 = waveOk and C_GREEN or C_RED
		else
			waveLbl.Text = string.format("Wave đọc được: %s/%d", cur and tostring(cur) or "?", total)
			waveLbl.TextColor3 = C_WHITE
		end
	else
		if info and info.needMod then
			waveLbl.Text = "Wave: chưa hiện (màn này cần modifier mới hiện số wave: bình thường)"
			waveLbl.TextColor3 = C_GREY
		elseif info then
			waveLbl.Text = "Wave: chưa hiện (màn này lẽ ra phải hiện ngay)"
			waveLbl.TextColor3 = C_ORANGE
		else
			waveLbl.Text = "Wave: chưa hiện"
			waveLbl.TextColor3 = C_GREY
		end
	end
	if waveOk ~= last.waveOk then
		if waveOk == true then logEvent("Wave khớp tên màn")
		elseif waveOk == false then logEvent("Wave LỆCH tên màn!") end
		last.waveOk = waveOk
	end

	-- so với cách đọc của hub
	local legacyKey = legacy and stageKey(legacy) or nil
	if legacy == nil then
		hubLbl.Text = "Hub v6 sẽ đọc: (không thấy)"
		hubLbl.TextColor3 = C_GREY
	elseif legacyKey == nil then
		hubLbl.Text = "Hub v6 sẽ đọc: " .. legacy .. " (không có số -> hub không nhận ra màn)"
		hubLbl.TextColor3 = C_ORANGE
	elseif legacyKey == key then
		hubLbl.Text = "Hub v6 sẽ đọc: " .. legacy .. " (giống)"
		hubLbl.TextColor3 = C_GREY
	else
		hubLbl.Text = "Hub v6 sẽ đọc: " .. legacy .. " (KHÁC!)"
		hubLbl.TextColor3 = C_ORANGE
	end

	-- kết luận
	local verdict, vcolor
	if atLobby then
		verdict, vcolor = "Đang ở sảnh: vào trận rồi mới kết luận được", C_GREY
	elseif not key then
		local extra = ""
		if hintCand then extra = extra .. " | chữ gần giống: " .. clip(hintCand.text, 28) end
		if wHint then extra = extra .. " | theo wave " .. tostring(total) .. ": " .. wHint end
		verdict, vcolor = "CHƯA ĐỌC ĐƯỢC TÊN MÀN (bấm QUÉT HẾT để xem mọi chữ)" .. extra, C_ORANGE
	elseif not info then
		verdict, vcolor = "Màn " .. key .. " chưa có script win", C_ORANGE
	elseif note == "nhiều" then
		verdict, vcolor = "CHÚ Ý: đang hiện NHIỀU tên màn khác nhau: " .. tostring(multiKeys), C_ORANGE
	elseif waveOk == false then
		verdict, vcolor = string.format("SAI: tên màn nói %d wave nhưng wave đọc được là %d", info.waves, total), C_RED
	elseif note == "ẩn" then
		verdict, vcolor = "CHÚ Ý: chỉ thấy nhãn tên màn đang ẨN", C_ORANGE
	elseif waveOk == true then
		verdict, vcolor = "OK: tên màn khớp số wave -> " .. info.tag, C_GREEN
	else
		verdict, vcolor = "OK: nhận ra bằng tên màn (chưa có wave để đối chiếu) -> " .. info.tag, C_GREEN
	end
	verdictLbl.Text = "KẾT LUẬN: " .. verdict
	verdictLbl.TextColor3 = vcolor

	lastSummary = string.format("[StageCheck] vi_tri=%s | man=%s | nhan=%s | script=%s | wave=%s | hub_v6=%s | gan_giong=%s | ket_luan=%s",
		atLobby and "SANH" or "TRAN",
		cand and cand.text or "?",
		cand and (cand.name .. "/" .. (cand.visible and "hien" or "AN")) or "?",
		info and info.tag or "?",
		total and (tostring(cur) .. "/" .. tostring(total)) or "chua hien",
		tostring(legacy),
		hintCand and hintCand.text or "?",
		verdict)

	-- nhật ký (mới nhất ở dưới)
	local from = math.max(1, #log - CFG.LOG_SHOW + 1)
	local lines = {}
	for i = from, #log do lines[#lines + 1] = clip(log[i], 56) end
	logLbl.Text = table.concat(lines, "\n")
end

task.spawn(function()
	while active do
		local ok, err = pcall(update)
		if not ok then warn("[StageCheck] lỗi: " .. tostring(err)) end
		task.wait(CFG.SCAN_TICK)
	end
end)

-- bắt đầu nhớ chữ hiện thoáng qua, rồi quét hết lần đầu (bảng tự mở)
for _, d in ipairs(playerGui:GetDescendants()) do hook(d) end
globalConns[#globalConns + 1] = playerGui.DescendantAdded:Connect(function(d) task.defer(hook, d) end)

task.spawn(function()
	task.wait(0.6)
	if active then runScan(false) end
end)
