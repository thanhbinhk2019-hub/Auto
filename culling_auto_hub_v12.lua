local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")

if not game:IsLoaded() then game.Loaded:Wait() end

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Tắt bản cũ đang chạy (kể cả script win chạy riêng) để không bị đặt trùng
if _G.CullingFullHudStop then pcall(_G.CullingFullHudStop) end
if _G.SeqSkipHudStop then pcall(_G.SeqSkipHudStop) end

-- ================= CẤU HÌNH =================
local CFG = {
	LOBBY_GATE_1 = Vector3.new(-155.45, 17.40, 2933.06),
	CULLING_TP2_POS = Vector3.new(5.52, -128.12, 2926.15),
	CULLING_WALK_POS = Vector3.new(17.46, -127.61, 2926.01),
	-- Gửi lệnh bắt đầu cho từng thang máy trong danh sách
	-- (Elevator4: theo SimpleSpy mới, Elevator5: theo script cũ)
	ELEVATOR_NAMES = { "Elevator4", "Elevator5" },

	ARRIVAL_DIST = 5.5,
	TELEPORT_AWAY_DIST = 25,
	WALK_TIMEOUT = 16,
	MATCH_SCAN_DELAY = 3.0,  -- vào trận ổn định bấy nhiêu giây mới bật script win
	START_RETRY_DELAY = 2.5,
	START_REMOTE_GAP = 0.5,
	LOOP_TICK = 0.35,

	NAME_CONFIRM_READS = 4,  -- ở vị trí 3 đọc cùng 1 tên đủ số lần này mới lưu
	NAME_TIMEOUT = 12,       -- đứng ở vị trí 3 quá từng này giây không thấy tên -> về vị trí 2 đi lại
	SAVE_FILE = "culling_ten_man.txt",
	SAVE_TTL = 600,          -- tên đã lưu quá 10 phút thì bỏ

	LOBBY_CONFIRM_TIME = 10, -- đang chạy script win thì phải thấy sảnh liên tục từng này giây mới tắt nó
	SHUTDOWN_DELAY = 3,      -- màn lạ: hiện thông báo từng này giây rồi tự tắt
}

-- Cấu hình chung của script win (giống CFG trong win_10wave / win_15wave / win_15wave_modifier)
local WIN_CFG = {
	startupWait = 3.0,
	skipTick = 0.45,
	upWait = 0.6, retryWait = 1.2,
	confirmTime = 3.0, -- chờ tối đa bấy nhiêu giây để thấy tower thay đổi
	near = 2.0,        -- sai số vị trí tower (stud)
	placeNear = 4,     -- đặt xong: tower mới cách chỗ định đặt <= bấy nhiêu stud thì tính là đã đặt
	pinataMax = 3, pinataTick = 0.5, -- bấm PressOnTentacle tối đa bấy nhiêu lần cho mỗi con PinataPayday
	modWait = 3, modTries = 10, -- gửi modifier lại mỗi modWait giây tới khi game hiện tổng wave
}

_G.CullingTestState = _G.CullingTestState or {} -- .saved = tên màn đã lưu, .playing = màn đang chơi ở server này
local STATE = _G.CullingTestState

local HUD_NAME = "CullingAutoTestGui"
local active = true

-- ================= 1. XÁC ĐỊNH TIỀN & WAVE =================
local function parseNumber(val)
	if typeof(val) == "number" then return val end
	if typeof(val) ~= "string" then return nil end

	local clean = val:gsub(",", ""):gsub("%$", ""):gsub("%s+", "")
	local mult = 1
	local suffix = clean:match("[kKmMbBtT]$")
	if suffix then
		suffix = suffix:upper()
		if suffix == "K" then mult = 1e3
		elseif suffix == "M" then mult = 1e6
		elseif suffix == "B" then mult = 1e9
		elseif suffix == "T" then mult = 1e12 end
		clean = clean:sub(1, -2)
	end

	local numStr = clean:match("%-?%d+%.?%d*")
	local n = tonumber(numStr)
	return n and (n * mult) or nil
end

local function getCurrentMoney()
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Name == "Gold" and obj.Text ~= "" then
			local n = parseNumber(obj.Text)
			if n then return n, obj.Text end
		end
	end

	local leaderstats = player:FindFirstChild("leaderstats")
	if leaderstats then
		for _, v in ipairs(leaderstats:GetChildren()) do
			if v:IsA("ValueBase") then
				local n = parseNumber(v.Value)
				if n then return n, tostring(v.Value) end
			end
		end
	end

	return nil, nil
end

-- Đổi "Sóng"/"SÓNG"/"Song" thành "wave" và bỏ thẻ RichText.
-- (Mẫu [oó] của script cũ so theo từng byte nên không khớp được chữ "ó" có dấu.)
local function normalizeWaveText(txt)
	local s = txt:gsub("<[^<>]->", ""):lower()
	return (s:gsub("sÓng", "wave"):gsub("sóng", "wave"):gsub("song", "wave"))
end

local function parseWaveText(txt, strictPairOnly)
	if typeof(txt) ~= "string" or txt == "" then return nil, nil end
	local s = normalizeWaveText(txt)

	-- chữ phần thưởng / thành tích, không phải bộ đếm wave của trận
	local low = txt:lower()
	if low:find("waves") or low:find("reward") or low:find("beaten") then
		return nil, nil
	end

	local cur, total = s:match("wave%s*:?%s*(%d+)%s*/%s*(%d+)")
	if cur then
		return tonumber(cur), tonumber(total)
	end

	if strictPairOnly then
		return nil, nil
	end

	-- nhãn tên Wave/Sóng có khi chỉ ghi "3/10"
	cur, total = s:match("(%d+)%s*/%s*(%d+)")
	if cur then
		return tonumber(cur), tonumber(total)
	end

	local single = s:match("wave%s*:?%s*(%d+)")
	if single then
		return tonumber(single), nil
	end

	return nil, nil
end

local function isShown(obj)
	while obj and obj ~= playerGui do
		if obj:IsA("GuiObject") and not obj.Visible then return false end
		if obj:IsA("LayerCollector") and not obj.Enabled then return false end
		obj = obj.Parent
	end
	return true
end

-- Chọn nhãn đáng tin nhất: có tổng wave > đang hiện trên màn hình > tên Wave/Sóng
local function getCurrentWave()
	local best, bestCur, bestTotal, bestText = 0, nil, nil, nil
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Text ~= "" then
			local named = obj.Name == "Wave" or obj.Name == "Sóng"
			-- bỏ qua bảng của chính script này (tránh tự đọc lại số mình vừa hiện)
			if (named or obj.Text:find("/", 1, true)) and not obj:FindFirstAncestor(HUD_NAME) then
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

-- ================= 2. TÊN MÀN: ĐỌC Ở SẢNH -> LƯU -> DÙNG TRONG TRẬN -> XOÁ =================
local function cleanText(t)
	local s = t:gsub("<[^<>]->", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	return s
end

-- tên màn đang HIỆN trên menu: nhãn "ColonyName" có chữ số (bỏ nhãn chỉ ghi "Kagoshima")
local function readStageNames()
	local names, seen = {}, {}
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if obj.Name == "ColonyName" and (obj:IsA("TextLabel") or obj:IsA("TextButton")) then
			local txt = cleanText(obj.Text)
			if txt:find("%d") and not seen[txt] and isShown(obj) then
				seen[txt] = true
				names[#names + 1] = txt
			end
		end
	end
	return names
end

-- "Kagoshima  1" -> "kagoshima 1"
local function stageKey(name)
	local city, num = tostring(name):lower():match("(%a+)%s*(%d+)")
	return city and (city .. " " .. num) or nil
end

-- Lưu ra file của executor để còn tên khi game chuyển sang server trận (_G là dự phòng)
local function saveStage(name)
	STATE.saved = { name = name, time = os.time() }
	if typeof(writefile) == "function" then pcall(writefile, CFG.SAVE_FILE, name .. "|" .. os.time()) end
end

local function loadStage()
	local saved = STATE.saved
	if typeof(readfile) == "function" then
		local ok, data = pcall(readfile, CFG.SAVE_FILE)
		if ok and typeof(data) == "string" then
			local name, t = data:match("^(.-)|(%d+)$")
			if name then saved = { name = name, time = tonumber(t) } end
		end
	end
	if saved and os.time() - saved.time <= CFG.SAVE_TTL then return saved.name end
	return nil
end

local function clearStage()
	STATE.saved = nil
	if typeof(writefile) == "function" then pcall(writefile, CFG.SAVE_FILE, "") end
	if typeof(delfile) == "function" then pcall(delfile, CFG.SAVE_FILE) end
end

local function getLives()
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if obj.Name == "LivesLeft" and (obj:IsA("TextLabel") or obj:IsA("TextButton")) then
			local n = obj.Text:match("(%d+)")
			if n then return tonumber(n) end
		end
	end
	return nil
end

-- ================= 4. TP, ĐI BỘ, TƯƠNG TÁC, BẮT ĐẦU =================
local function getCharacterAndParts()
	local char = player.Character
	if not char then return nil, nil, nil end
	local root = char:FindFirstChild("HumanoidRootPart")
	local hum = char:FindFirstChildOfClass("Humanoid")
	return char, root, hum
end

local function walkToPosition(targetPos, setActionFn, stageLabel, activeRef)
	local _, root, hum = getCharacterAndParts()
	if not root or not hum then return false end

	local startClock = os.clock()
	local lastMoveCmd = 0
	local lastStuckCheck = os.clock()
	local lastCheckPos = root.Position

	while activeRef() do
		local _, curRoot, curHum = getCharacterAndParts()
		if not curRoot or not curHum then
			return false
		end

		local dist = (curRoot.Position - targetPos).Magnitude
		if dist <= CFG.ARRIVAL_DIST then
			return true
		end

		if os.clock() - startClock >= CFG.WALK_TIMEOUT then
			return false
		end

		if os.clock() - lastMoveCmd >= 0.25 then
			lastMoveCmd = os.clock()
			local dir = (targetPos - curRoot.Position)
			local stepVec = dir.Magnitude > 5 and (dir.Unit * 5) or dir
			local nextGoal = Vector3.new(curRoot.Position.X + stepVec.X, targetPos.Y, curRoot.Position.Z + stepVec.Z)

			pcall(function()
				curHum.PlatformStand = false
				if curHum.WalkSpeed < 16 then
					curHum.WalkSpeed = 16
				end
				curHum:MoveTo(nextGoal)
			end)
		end

		if os.clock() - lastStuckCheck >= 1.2 then
			local movedDist = (curRoot.Position - lastCheckPos).Magnitude
			lastCheckPos = curRoot.Position
			lastStuckCheck = os.clock()
			if movedDist < 0.8 then
				pcall(function()
					curHum.Jump = true
					curHum:MoveTo(targetPos)
				end)
			end
		end

		if setActionFn then
			setActionFn(string.format("%s (cách %.1fm)...", stageLabel or "Đang đi bộ tới đích", dist))
		end

		task.wait(0.15)
	end

	return false
end

local function getPromptPosition(prompt)
	local parent = prompt.Parent
	if not parent then return nil end
	if parent:IsA("Attachment") then
		return parent.WorldPosition
	elseif parent:IsA("BasePart") then
		return parent.Position
	elseif parent:IsA("Model") then
		local part = parent.PrimaryPart or parent:FindFirstChildWhichIsA("BasePart", true)
		return part and part.Position or nil
	end
	return nil
end

local function findNearestPrompt(maxDistOverride)
	local _, root = getCharacterAndParts()
	if not root then return nil end
	local nearest, nearestDist = nil, math.huge
	for _, obj in ipairs(workspace:GetDescendants()) do
		if obj:IsA("ProximityPrompt") and obj.Enabled then
			local pos = getPromptPosition(obj)
			if pos then
				local d = (root.Position - pos).Magnitude
				local limit = maxDistOverride or obj.MaxActivationDistance
				if d <= limit and d < nearestDist then
					nearest = obj
					nearestDist = d
				end
			end
		end
	end
	return nearest
end

local function triggerPromptSafe(prompt)
	if not prompt or not prompt.Parent or not prompt.Enabled then return false end
	if typeof(fireproximityprompt) ~= "function" then return false end
	return pcall(function()
		fireproximityprompt(prompt)
	end)
end

-- Gửi TryToStart rồi Start (đúng 2 lệnh trong SimpleSpy) cho từng thang máy
local function fireStartRemotes()
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local cgtRemotes = remotes and remotes:FindFirstChild("CullingGamesTeleporters")
	if not cgtRemotes then return false end

	local sent = false
	for _, elevatorName in ipairs(CFG.ELEVATOR_NAMES) do
		for _, remoteName in ipairs({ "TryToStart", "Start" }) do
			local teleporters = workspace:FindFirstChild("CullingGamesTeleporters")
			local elevator = teleporters and teleporters:FindFirstChild(elevatorName)
			local remote = cgtRemotes:FindFirstChild(remoteName)
			if active and elevator and remote then
				if pcall(function() remote:FireServer(elevator) end) then
					sent = true
				end
				task.wait(CFG.START_REMOTE_GAP)
			end
		end
	end
	return sent
end

-- ================= 5. BỘ CHẠY SCRIPT WIN =================
-- Khung lấy nguyên từ 3 script win mới (win_10wave / win_15wave / win_15wave_modifier):
-- mỗi bước chỉ tính là xong khi nhìn thấy thay đổi thật trong workspace.Towers
-- (tower mới xuất hiện / tower đúng chỗ lên cấp / tower biến mất), không dựa vào chữ tiền.

-- ID tướng (theo SimpleSpy)
local FBA = "3a4f9c5c-dcfc-46aa-ad1e-be37e88c9c66"     -- FingerBearerAwk
local SA = "b1721058-54cb-46f8-82ef-8dac1e8670af"      -- SorcererAgent
local TUONG_X = "348f2cd1-e2e9-48c8-a13b-589f09bc0654" -- SoulCurse
local TUONG_Y = "a7976e77-c58a-44c6-bde9-d9710fd14ac2" -- StrongestSorcerer

local function towerFolder() return workspace:FindFirstChild("Towers") end
local function allTowers()
	local f = towerFolder()
	return f and f:GetChildren() or {}
end

local function getTowerPos(t)
	local part = t:FindFirstChild("HumanoidRootPart") or (t:IsA("Model") and t.PrimaryPart)
	if part then return part.Position end
	local ok, cf = pcall(function() return t:GetPivot() end)
	return ok and cf and cf.Position or nil
end

-- "SorcererAgent3" -> "SorcererAgent", 3   ("SorcererAgent" = cấp 1)
local function splitName(name)
	local base, lv = string.match(name, "^(.-)(%d*)$")
	return base, tonumber(lv) or 1
end

local function flatDist(a, b)
	local dx, dz = a.X - b.X, a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

-- tower đúng tên (base = nil: tên nào cũng được) nằm ngay tại pos (pos = nil: không xét vị trí)
local function findTower(base, pos)
	local best, bestLv = nil, 0
	for _, t in ipairs(allTowers()) do
		local b, lv = splitName(t.Name)
		if (base == nil or b == base) and lv > bestLv then
			local p = pos and getTowerPos(t)
			if not pos or (p and flatDist(p, pos) <= WIN_CFG.near) then
				best, bestLv = t, lv
			end
		end
	end
	return best, bestLv
end

local function waitFor(ctx, timeout, cond)
	local deadline = os.clock() + timeout
	while ctx.alive() do
		if cond() then return true end
		if os.clock() >= deadline then return false end
		task.wait(0.15)
	end
	return false
end

-- ----- các hành động (thấy thay đổi thật mới qua bước kế) -----
local function doModifier(ctx, s, lbl)
	for i = 1, WIN_CFG.modTries do
		ctx.setStep(string.format("%s [lần %d]", lbl, i))
		ctx.remotes.CullingGames.ChooseModifiers:FireServer(nil, true) -- SimpleSpy: args = { [2] = true } (tham số 1 để trống)
		-- game nhận modifier thì mới hiện tổng số wave; chưa hiện thì gửi lại
		local accepted = waitFor(ctx, WIN_CFG.modWait, function()
			local _, total = getCurrentWave()
			return total ~= nil and total > 0
		end)
		if accepted or not ctx.alive() then break end
	end
	task.wait(1)
end

local function doSpawn(ctx, s, lbl)
	local pos = s.cf.Position
	local tries = 0
	while ctx.alive() do
		local have = findTower(nil, pos)
		if have then ctx.spots[s.spot] = getTowerPos(have); return end -- chỗ này đã có tower
		tries = tries + 1
		ctx.setStep(string.format("%s [lần %d]", lbl, tries))
		local old = {}
		for _, o in ipairs(allTowers()) do old[o] = true end
		local ok, res = pcall(function() return ctx.functions.SpawnNewTower:InvokeServer(s.towerId, s.cf) end)
		local placed = waitFor(ctx, (ok and res == false) and 0.3 or WIN_CFG.confirmTime, function()
			for _, o in ipairs(allTowers()) do
				local p = not old[o] and getTowerPos(o)
				if p and flatDist(p, pos) <= WIN_CFG.placeNear then ctx.spots[s.spot] = p; return true end
			end
			return false
		end)
		if placed then task.wait(WIN_CFG.upWait); return end
		task.wait(WIN_CFG.retryWait)
	end
end

local function doUpgrade(ctx, s, lbl)
	local base, from = splitName(s.targetName)
	local pos = s.spot and ctx.spots[s.spot]
	local function done()
		local _, lv = findTower(base, pos)
		return lv > from
	end
	local tries = 0
	while ctx.alive() and not done() do
		local t = findTower(base, pos)
		if t then
			tries = tries + 1
			ctx.setStep(string.format("%s [lần %d]", lbl, tries))
			local ok, res = pcall(function() return ctx.functions.UpgradeTower:InvokeServer(t) end)
			local up = waitFor(ctx, (ok and res == false) and 0.3 or WIN_CFG.confirmTime, function()
				return done() or t.Parent ~= towerFolder() -- model cũ bị thay = đã lên cấp
			end)
			if up then task.wait(WIN_CFG.upWait); return end
		else
			ctx.setStep(lbl .. " [chưa thấy tower]")
		end
		task.wait(WIN_CFG.retryWait)
	end
end

local function doSell(ctx, s, lbl)
	while ctx.alive() and s.wave and ((getCurrentWave()) or 0) < s.wave do
		ctx.setStep(string.format("%s [chờ wave %d]", lbl, s.wave))
		task.wait(0.3)
	end
	local base = splitName(s.targetName)
	while ctx.alive() do
		local t = findTower(base, ctx.spots[s.spot])
		if not t then return end -- đã bán
		ctx.setStep(lbl)
		pcall(function() return ctx.functions.SellTower:InvokeServer(t) end)
		if waitFor(ctx, WIN_CFG.confirmTime, function() return t.Parent ~= towerFolder() end) then task.wait(WIN_CFG.upWait); return end
		task.wait(WIN_CFG.retryWait)
	end
end

local NAMES = { modifier = "Bật modifier", spawn = "Đặt", upgrade = "Nâng", sell = "Bán" }
local RUN = { modifier = doModifier, spawn = doSpawn, upgrade = doUpgrade, sell = doSell }

local function startWinPlan(plan, setStatus)
	local ctx = { dead = false, spots = {} }
	ctx.alive = function() return active and not ctx.dead end
	ctx.setStep = function(t)
		if ctx.alive() then setStatus("[" .. plan.tag .. "] " .. tostring(t)) end
	end

	task.spawn(function()
		ctx.functions = ReplicatedStorage:WaitForChild("Functions", 15)
		ctx.remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
		if not ctx.functions or not ctx.remotes then
			ctx.setStep("Lỗi: không thấy Functions / Remotes")
			return
		end

		-- nhớ tiến độ: lỡ chạy lại script giữa trận thì làm tiếp, không đặt/bán lại từ đầu
		local key = plan.tag .. "|" .. tostring(game.JobId)
		if not (_G.AutoWinRun and _G.AutoWinRun.key == key and #allTowers() > 0) then
			_G.AutoWinRun = { key = key, done = 0, spots = {} }
		end
		local run = _G.AutoWinRun
		ctx.spots = run.spots -- vị trí thật của từng chỗ đặt (F1, S1, ...)

		-- skip wave (chỉ chạy khi plan.skipWaves có wave; {} = không skip)
		task.spawn(function()
			while ctx.alive() do
				pcall(function()
					local w = getCurrentWave()
					if w and plan.skipWaves and plan.skipWaves[w] then
						local vs = ctx.remotes:FindFirstChild("VoteSkip")
						if vs and vs:IsA("RemoteEvent") then vs:FireServer()
						elseif vs and vs:IsA("RemoteFunction") then vs:InvokeServer() end
					end
				end)
				task.wait(WIN_CFG.skipTick)
			end
		end)

		-- AutoSkip: tới đúng wave trong plan.autoSkipWaves thì gửi 1 lần (đã qua wave đó thì thôi)
		if plan.autoSkipWaves then
			run.autoFired = run.autoFired or {} -- wave nào đã gửi rồi (chạy lại script giữa trận không gửi trùng)
			task.spawn(function()
				while ctx.alive() do
					pcall(function()
						local w = getCurrentWave()
						if w and plan.autoSkipWaves[w] and not run.autoFired[w] then
							ctx.remotes.AutoSkip:FireServer()
							run.autoFired[w] = true
							print("[AutoSkip] đã gửi ở wave " .. w)
						end
					end)
					task.wait(0.25)
				end
			end)
		end

		-- bấm PinataPayday khi nó xuất hiện (có trong bản ghi)
		task.spawn(function()
			local pressed = {}
			while ctx.alive() do
				pcall(function()
					local mobs = workspace:FindFirstChild("Mobs")
					local mob = mobs and mobs:FindFirstChild("PinataPayday")
					if mob and (pressed[mob] or 0) < WIN_CFG.pinataMax then
						pressed[mob] = (pressed[mob] or 0) + 1
						ctx.remotes.PressOnTentacle:FireServer(mob)
					end
				end)
				task.wait(WIN_CFG.pinataTick)
			end
		end)

		local t0 = os.clock()
		while ctx.alive() and (os.clock() - t0) < WIN_CFG.startupWait do
			ctx.setStep(string.format("Đợi %.1fs rồi đặt...", math.max(0, WIN_CFG.startupWait - (os.clock() - t0))))
			task.wait(0.1)
		end
		for i = run.done + 1, #plan.steps do
			if not ctx.alive() then break end
			local s = plan.steps[i]
			local lbl = string.format("%d/%d %s %s", i, #plan.steps, NAMES[s.action], s.targetName or s.spot or "")
			while ctx.alive() do
				local ok, err = pcall(RUN[s.action], ctx, s, lbl)
				if ok then break end
				ctx.setStep("Lỗi: " .. tostring(err))
				task.wait(2)
			end
			if ctx.alive() then run.done = i end
		end
		if ctx.alive() then ctx.setStep("Xong hết các bước!") end
	end)

	return ctx
end

-- ================= 6. DANH SÁCH BƯỚC CỦA TỪNG SCRIPT WIN =================
-- Lấy nguyên văn từ 3 file script win. Mỗi bước: spawn (đặt) / upgrade (nâng) / sell (bán) / modifier.
-- spot = tên chỗ đặt (F1, S1, X1...) để các bước nâng/bán tìm đúng tower theo vị trí thật.

-- ----- 10 WAVE (win_10wave.lua) -----
local STEPS_10 = {
	{ stepId = 1, action = "modifier" },
	{ stepId = 2, action = "spawn", spot = "F1", towerId = FBA, cf = CFrame.new(8.78494644165039, 47.32311248779297, -120.12777709960938) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 3, action = "spawn", spot = "S1", towerId = SA, cf = CFrame.new(-28.288164138793945, 47.150733947753906, -115.36994934082031) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 4, action = "spawn", spot = "S2", towerId = SA, cf = CFrame.new(-15.416088104248047, 47.150733947753906, -114.0208969116211) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 5, action = "spawn", spot = "S3", towerId = SA, cf = CFrame.new(-23.8569278717041, 47.15073776245117, -135.13589477539062) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 6, action = "spawn", spot = "S4", towerId = SA, cf = CFrame.new(-11.378095626831055, 47.15073776245117, -132.79632568359375) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 7, action = "upgrade", targetName = "SorcererAgent", spot = "S1" },
	{ stepId = 8, action = "upgrade", targetName = "SorcererAgent", spot = "S2" },
	{ stepId = 9, action = "upgrade", targetName = "SorcererAgent", spot = "S3" },
	{ stepId = 10, action = "spawn", spot = "X1", towerId = TUONG_X, cf = CFrame.new(21.270647048950195, 47.150047302246094, -120.36087799072266) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 11, action = "upgrade", targetName = "SorcererAgent2", spot = "S1" },
	{ stepId = 12, action = "upgrade", targetName = "SorcererAgent", spot = "S4" },
	{ stepId = 13, action = "sell", targetName = "FingerBearerAwk", spot = "F1" },
	{ stepId = 14, action = "upgrade", targetName = "SorcererAgent2", spot = "S2" },
	{ stepId = 15, action = "upgrade", targetName = "SorcererAgent2", spot = "S3" },
	{ stepId = 16, action = "spawn", spot = "Y1", towerId = TUONG_Y, cf = CFrame.new(22.13236427307129, 47.150047302246094, -116.73391723632812) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 17, action = "upgrade", targetName = "SorcererAgent2", spot = "S4" },
	{ stepId = 18, action = "upgrade", targetName = "SorcererAgent3", spot = "S1" },
	{ stepId = 19, action = "upgrade", targetName = "SorcererAgent3", spot = "S2" },
	{ stepId = 20, action = "upgrade", targetName = "SorcererAgent3", spot = "S3" },
	{ stepId = 21, action = "upgrade", targetName = "SorcererAgent3", spot = "S4" },
	{ stepId = 22, action = "upgrade", targetName = "SoulCurse" },
	{ stepId = 23, action = "upgrade", targetName = "SoulCurse2" },
	{ stepId = 24, action = "spawn", spot = "F2", towerId = FBA, cf = CFrame.new(16.23560905456543, 47.32311248779297, -119.80097961425781) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 25, action = "upgrade", targetName = "FingerBearerAwk", spot = "F2" },
	{ stepId = 26, action = "upgrade", targetName = "FingerBearerAwk2", spot = "F2" },
	{ stepId = 27, action = "spawn", spot = "F3", towerId = FBA, cf = CFrame.new(8.575176239013672, 47.32311248779297, -119.66997528076172) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 28, action = "upgrade", targetName = "FingerBearerAwk", spot = "F3" },
	{ stepId = 29, action = "upgrade", targetName = "FingerBearerAwk2", spot = "F3" },
	{ stepId = 30, action = "spawn", spot = "F4", towerId = FBA, cf = CFrame.new(29.139137268066406, 47.335365295410156, -117.78848266601562) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 31, action = "upgrade", targetName = "FingerBearerAwk", spot = "F4" },
	{ stepId = 32, action = "upgrade", targetName = "FingerBearerAwk2", spot = "F4" },
	{ stepId = 33, action = "sell", targetName = "SorcererAgent", spot = "S1", wave = 10 },
	{ stepId = 34, action = "sell", targetName = "SorcererAgent", spot = "S2", wave = 10 },
	{ stepId = 35, action = "sell", targetName = "SorcererAgent", spot = "S3", wave = 10 },
	{ stepId = 36, action = "sell", targetName = "SorcererAgent", spot = "S4", wave = 10 },
	-- nâng thêm cuối trận (đủ tiền thì nâng)
	{ stepId = 37, action = "upgrade", targetName = "FingerBearerAwk3", spot = "F2" },
	{ stepId = 38, action = "upgrade", targetName = "FingerBearerAwk3", spot = "F3" },
	{ stepId = 39, action = "upgrade", targetName = "FingerBearerAwk3", spot = "F4" },
	{ stepId = 40, action = "upgrade", targetName = "SoulCurse3" },
}

-- ----- 15 WAVE KHÔNG MODIFIER = KAGOSHIMA 2 (win_15wave_2.lua, log 01/12) -----
local STEPS_15 = {
	{ stepId = 1, action = "spawn", spot = "F1", towerId = FBA, cf = CFrame.new(11.738422393798828, 47.32311248779297, -119.54156494140625) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #12
	{ stepId = 2, action = "spawn", spot = "S1", towerId = SA, cf = CFrame.new(-36.781532287597656, 47.15073776245117, -109.25247955322266) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #22
	{ stepId = 3, action = "spawn", spot = "S2", towerId = SA, cf = CFrame.new(-30.636850357055664, 47.15073776245117, -109.65744018554688) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #27
	{ stepId = 4, action = "spawn", spot = "S3", towerId = SA, cf = CFrame.new(-30.350011825561523, 47.150733947753906, -114.04399108886719) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #37
	{ stepId = 5, action = "spawn", spot = "S4", towerId = SA, cf = CFrame.new(-35.887298583984375, 47.150733947753906, -115.1124267578125) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #45
	{ stepId = 6, action = "upgrade", targetName = "SorcererAgent", spot = "S1" }, -- Log #53
	{ stepId = 7, action = "upgrade", targetName = "SorcererAgent", spot = "S2" }, -- Log #57
	{ stepId = 8, action = "spawn", spot = "X1", towerId = TUONG_X, cf = CFrame.new(16.76403045654297, 47.150047302246094, -120.03379821777344) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #77
	{ stepId = 9, action = "upgrade", targetName = "SorcererAgent", spot = "S3" }, -- Log #95
	{ stepId = 10, action = "upgrade", targetName = "SorcererAgent", spot = "S4" }, -- Log #111
	{ stepId = 11, action = "upgrade", targetName = "SorcererAgent2", spot = "S1" }, -- Log #114
	{ stepId = 12, action = "upgrade", targetName = "SorcererAgent2", spot = "S2" }, -- Log #138
	{ stepId = 13, action = "upgrade", targetName = "SorcererAgent2", spot = "S3" }, -- Log #148
	{ stepId = 14, action = "spawn", spot = "F2", towerId = FBA, cf = CFrame.new(-40.74983215332031, 47.323116302490234, -110.22679901123047) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #156
	{ stepId = 15, action = "spawn", spot = "F3", towerId = FBA, cf = CFrame.new(-25.942522048950195, 47.32311248779297, -107.3379135131836) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #162
	{ stepId = 16, action = "spawn", spot = "Y1", towerId = TUONG_Y, cf = CFrame.new(25.242847442626953, 47.16230010986328, -117.83087921142578) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #171
	{ stepId = 17, action = "upgrade", targetName = "SorcererAgent2", spot = "S4" }, -- Log #181
	{ stepId = 18, action = "spawn", spot = "F4", towerId = FBA, cf = CFrame.new(-32.80238723754883, 47.32311248779297, -117.45056915283203) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #187
	{ stepId = 19, action = "upgrade", targetName = "SorcererAgent3", spot = "S1" }, -- Log #200
	{ stepId = 20, action = "upgrade", targetName = "SorcererAgent3", spot = "S2" }, -- Log #204
	{ stepId = 21, action = "upgrade", targetName = "SorcererAgent3", spot = "S3" }, -- Log #208
	{ stepId = 22, action = "upgrade", targetName = "SorcererAgent3", spot = "S4" }, -- Log #234
	{ stepId = 23, action = "upgrade", targetName = "SorcererAgent4", spot = "S1" }, -- Log #254
	{ stepId = 24, action = "upgrade", targetName = "SoulCurse" }, -- Log #260
	{ stepId = 25, action = "sell", targetName = "FingerBearerAwk", spot = "F1" }, -- Log #264
	{ stepId = 26, action = "upgrade", targetName = "SorcererAgent4", spot = "S2" }, -- Log #290
	{ stepId = 27, action = "upgrade", targetName = "SoulCurse2" }, -- Log #297
	{ stepId = 28, action = "upgrade", targetName = "SorcererAgent4", spot = "S3" }, -- Log #304
	{ stepId = 29, action = "upgrade", targetName = "SorcererAgent4", spot = "S4" }, -- Log #310
	{ stepId = 30, action = "sell", targetName = "StrongestSorcerer", spot = "Y1" }, -- Log #319
	{ stepId = 31, action = "spawn", spot = "Y2", towerId = TUONG_Y, cf = CFrame.new(13.196527481079102, 47.150047302246094, -118.69367980957031) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #326
	{ stepId = 32, action = "upgrade", targetName = "StrongestSorcerer" }, -- Log #333
	{ stepId = 33, action = "upgrade", targetName = "StrongestSorcerer2" }, -- Log #346
	{ stepId = 34, action = "upgrade", targetName = "StrongestSorcerer3" }, -- Log #360
	{ stepId = 35, action = "upgrade", targetName = "StrongestSorcerer4" }, -- Log #367
	{ stepId = 36, action = "upgrade", targetName = "SoulCurse3" }, -- Log #372
	{ stepId = 37, action = "upgrade", targetName = "SoulCurse4" }, -- Log #373
}

-- ----- 15 WAVE CÓ MODIFIER = MAP 3 (win_15wave_modifier.lua) -----
local STEPS_15_MOD = {
	{ stepId = 1, action = "modifier" },
	{ stepId = 2, action = "spawn", spot = "F1", towerId = FBA, cf = CFrame.new(-7.324654579162598, 33.375213623046875, -116.02299499511719) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 3, action = "spawn", spot = "S1", towerId = SA, cf = CFrame.new(9.884318351745605, 33.20283508300781, -135.44558715820312) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 4, action = "spawn", spot = "S2", towerId = SA, cf = CFrame.new(2.9756603240966797, 33.20283508300781, -135.43032836914062) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 5, action = "spawn", spot = "S3", towerId = SA, cf = CFrame.new(6.734036445617676, 33.20283508300781, -129.10594177246094) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 6, action = "spawn", spot = "S4", towerId = SA, cf = CFrame.new(-0.4660787582397461, 33.20283508300781, -134.38861083984375) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 7, action = "spawn", spot = "X1", towerId = TUONG_X, cf = CFrame.new(-14.96273422241211, 33.2021484375, -103.3991470336914) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 8, action = "upgrade", targetName = "SorcererAgent", spot = "S1" },
	{ stepId = 9, action = "upgrade", targetName = "SorcererAgent", spot = "S2" },
	{ stepId = 10, action = "upgrade", targetName = "SorcererAgent2", spot = "S1" },
	{ stepId = 11, action = "spawn", spot = "Y1", towerId = TUONG_Y, cf = CFrame.new(-15.658488273620605, 33.2021484375, -107.14480590820312) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 12, action = "upgrade", targetName = "SorcererAgent", spot = "S3" },
	{ stepId = 13, action = "upgrade", targetName = "SorcererAgent", spot = "S4" },
	{ stepId = 14, action = "upgrade", targetName = "SorcererAgent2", spot = "S2" },
	{ stepId = 15, action = "upgrade", targetName = "SorcererAgent2", spot = "S3" },
	{ stepId = 16, action = "upgrade", targetName = "SorcererAgent3", spot = "S1" },
	{ stepId = 17, action = "upgrade", targetName = "SorcererAgent2", spot = "S4" },
	{ stepId = 18, action = "upgrade", targetName = "SorcererAgent3", spot = "S2" },
	{ stepId = 19, action = "upgrade", targetName = "SorcererAgent3", spot = "S3" },
	{ stepId = 20, action = "spawn", spot = "F2", towerId = FBA, cf = CFrame.new(2.9874114990234375, 33.375213623046875, -139.34896850585938) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 21, action = "sell", targetName = "FingerBearerAwk", spot = "F2" },
	{ stepId = 22, action = "spawn", spot = "F3", towerId = FBA, cf = CFrame.new(0.016646385192871094, 33.375213623046875, -126.74459075927734) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) },
	{ stepId = 23, action = "upgrade", targetName = "SoulCurse" },
	{ stepId = 24, action = "upgrade", targetName = "SorcererAgent3", spot = "S4" },
	{ stepId = 25, action = "upgrade", targetName = "SoulCurse2" },
	{ stepId = 26, action = "upgrade", targetName = "SorcererAgent4", spot = "S1" },
	{ stepId = 27, action = "upgrade", targetName = "SorcererAgent4", spot = "S2" },
	{ stepId = 28, action = "upgrade", targetName = "SorcererAgent4", spot = "S3" },
	{ stepId = 29, action = "upgrade", targetName = "SorcererAgent4", spot = "S4" },
	{ stepId = 30, action = "upgrade", targetName = "StrongestSorcerer" },
	{ stepId = 31, action = "upgrade", targetName = "StrongestSorcerer2" },
	{ stepId = 32, action = "upgrade", targetName = "StrongestSorcerer3" },
	{ stepId = 33, action = "upgrade", targetName = "StrongestSorcerer4" },
	{ stepId = 34, action = "upgrade", targetName = "SoulCurse3" },
}

-- ----- KYOTO 2 (win_15wave_348_1.lua, log 02/12): 15 wave, không modifier, bán FBA đầu ở wave 2 -----
local STEPS_K2 = {
	{ stepId = 1, action = "spawn", spot = "F1", towerId = FBA, cf = CFrame.new(-13.735392570495605, 33.375213623046875, -116.31646728515625) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #9
	{ stepId = 2, action = "spawn", spot = "S1", towerId = SA, cf = CFrame.new(10.33569622039795, 33.20283508300781, -144.29351806640625) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #18
	{ stepId = 3, action = "spawn", spot = "S2", towerId = SA, cf = CFrame.new(10.242506980895996, 33.20283508300781, -137.7519073486328) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #33
	{ stepId = 4, action = "spawn", spot = "S3", towerId = SA, cf = CFrame.new(6.675692558288574, 33.20283508300781, -146.56524658203125) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #44
	{ stepId = 5, action = "spawn", spot = "S4", towerId = SA, cf = CFrame.new(5.614666938781738, 33.20283508300781, -140.60215759277344) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #51
	{ stepId = 6, action = "sell", targetName = "FingerBearerAwk", spot = "F1", wave = 2 }, -- Log #64 (chờ tới wave 2 mới bán)
	{ stepId = 7, action = "spawn", spot = "X1", towerId = TUONG_X, cf = CFrame.new(-16.087345123291016, 33.2021484375, -104.5635757446289) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #71
	{ stepId = 8, action = "upgrade", targetName = "SorcererAgent", spot = "S1" }, -- Log #79
	{ stepId = 9, action = "upgrade", targetName = "SorcererAgent", spot = "S2" }, -- Log #88
	{ stepId = 10, action = "upgrade", targetName = "SorcererAgent", spot = "S3" }, -- Log #97
	{ stepId = 11, action = "upgrade", targetName = "SorcererAgent", spot = "S4" }, -- Log #104
	{ stepId = 12, action = "spawn", spot = "Y1", towerId = TUONG_Y, cf = CFrame.new(-14.606919288635254, 33.2021484375, -110.37178039550781) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #121
	{ stepId = 13, action = "upgrade", targetName = "SorcererAgent2", spot = "S1" }, -- Log #128
	{ stepId = 14, action = "upgrade", targetName = "SorcererAgent2", spot = "S2" }, -- Log #132
	{ stepId = 15, action = "upgrade", targetName = "SorcererAgent3", spot = "S1" }, -- Log #133
	{ stepId = 16, action = "upgrade", targetName = "SorcererAgent2", spot = "S3" }, -- Log #136
	{ stepId = 17, action = "upgrade", targetName = "SorcererAgent2", spot = "S4" }, -- Log #151
	{ stepId = 18, action = "upgrade", targetName = "SorcererAgent3", spot = "S2" }, -- Log #152
	{ stepId = 19, action = "upgrade", targetName = "SorcererAgent3", spot = "S3" }, -- Log #178
	{ stepId = 20, action = "upgrade", targetName = "SorcererAgent4", spot = "S1" }, -- Log #181
	{ stepId = 21, action = "upgrade", targetName = "SorcererAgent3", spot = "S4" }, -- Log #184
	{ stepId = 22, action = "upgrade", targetName = "SoulCurse" }, -- Log #194
	{ stepId = 23, action = "upgrade", targetName = "SoulCurse2" }, -- Log #195
	{ stepId = 24, action = "upgrade", targetName = "SorcererAgent4", spot = "S2" }, -- Log #208
	{ stepId = 25, action = "upgrade", targetName = "SorcererAgent4", spot = "S3" }, -- Log #228
	{ stepId = 26, action = "upgrade", targetName = "SorcererAgent4", spot = "S4" }, -- Log #237
	{ stepId = 27, action = "upgrade", targetName = "StrongestSorcerer" }, -- Log #244
	{ stepId = 28, action = "spawn", spot = "F2", towerId = FBA, cf = CFrame.new(1.3402395248413086, 33.375213623046875, -140.61679077148438) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #264
	{ stepId = 29, action = "spawn", spot = "F3", towerId = FBA, cf = CFrame.new(13.690455436706543, 33.375213623046875, -141.2819366455078) * CFrame.Angles(-3.1415927410125732, -8.742277657347586e-08, -3.1415927410125732) }, -- Log #272
	{ stepId = 30, action = "upgrade", targetName = "StrongestSorcerer2" }, -- Log #278
	{ stepId = 31, action = "upgrade", targetName = "StrongestSorcerer3" }, -- Log #285
	{ stepId = 32, action = "upgrade", targetName = "SoulCurse3" }, -- Log #291
	{ stepId = 33, action = "upgrade", targetName = "StrongestSorcerer4" }, -- Log #308
}

-- skipWaves: wave muốn tự skip, vd { [8] = true, [9] = true }. {} = không skip (các bản ghi đều không skip).
local WIN_PLANS = {
	w10 = { tag = "10W", skipWaves = {}, steps = STEPS_10 },
	-- autoSkipWaves: tới các wave này gửi Remotes.AutoSkip đúng 1 lần (wave 3 gửi, wave 4 gửi lại)
	w15 = { tag = "15W", skipWaves = {}, autoSkipWaves = { [3] = true, [4] = true }, steps = STEPS_15 },
	w15mod = { tag = "15W-MOD (map 3)", skipWaves = {}, steps = STEPS_15_MOD },
	k2 = { tag = "KYOTO2", skipWaves = {}, autoSkipWaves = { [3] = true, [4] = true }, steps = STEPS_K2 },
}

-- Chọn script win theo TÊN MÀN đọc ở sảnh (viết thường). Tên khác -> script tự tắt.
local STAGE_PLANS = {
	["kagoshima 1"] = WIN_PLANS.w10,    -- 10 wave
	["kagoshima 2"] = WIN_PLANS.w15,    -- 15 wave, không cần modifier
	["kyoto 1"] = WIN_PLANS.w15mod,     -- 15 wave, cần modifier
	["kyoto 2"] = WIN_PLANS.k2,         -- 15 wave, không cần modifier
}

-- ================= 7. BẢNG TIỀN & WAVE + MENU NHỎ KÉO THẢ ĐƯỢC =================
local function attachGui(gui)
	if typeof(gethui) == "function" then
		local ok, h = pcall(gethui)
		if ok and typeof(h) == "Instance" then
			gui.Parent = h
			return
		end
	end
	gui.Parent = playerGui or CoreGui
end

local sg = Instance.new("ScreenGui")
sg.Name = HUD_NAME
sg.ResetOnSpawn = false
sg.IgnoreGuiInset = true
sg.DisplayOrder = 999999
pcall(function()
	attachGui(sg)
end)

local statsBox = Instance.new("Frame")
statsBox.Size = UDim2.fromOffset(215, 56)
statsBox.Position = UDim2.fromOffset(18, 60)
statsBox.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
statsBox.BorderSizePixel = 1
statsBox.BorderColor3 = Color3.fromRGB(90, 160, 255)
statsBox.Active = true
statsBox.Draggable = true
statsBox.Parent = sg

local moneyLbl = Instance.new("TextLabel")
moneyLbl.Size = UDim2.new(1, -10, 0, 24)
moneyLbl.Position = UDim2.fromOffset(6, 2)
moneyLbl.BackgroundTransparency = 1
moneyLbl.Font = Enum.Font.SourceSansBold
moneyLbl.TextSize = 14
moneyLbl.TextColor3 = Color3.fromRGB(255, 215, 70)
moneyLbl.TextXAlignment = Enum.TextXAlignment.Left
moneyLbl.TextTruncate = Enum.TextTruncate.AtEnd
moneyLbl.Text = "Tiền: ..."
moneyLbl.Parent = statsBox

local waveLbl = Instance.new("TextLabel")
waveLbl.Size = UDim2.new(1, -10, 0, 24)
waveLbl.Position = UDim2.fromOffset(6, 28)
waveLbl.BackgroundTransparency = 1
waveLbl.Font = Enum.Font.SourceSansBold
waveLbl.TextSize = 14
waveLbl.TextColor3 = Color3.fromRGB(115, 215, 255)
waveLbl.TextXAlignment = Enum.TextXAlignment.Left
waveLbl.TextTruncate = Enum.TextTruncate.AtEnd
waveLbl.Text = "Wave: ..."
waveLbl.Parent = statsBox

local menuBox = Instance.new("Frame")
menuBox.Size = UDim2.fromOffset(285, 86)
menuBox.Position = UDim2.fromOffset(18, 124)
menuBox.BackgroundColor3 = Color3.fromRGB(22, 24, 30)
menuBox.BorderSizePixel = 1
menuBox.BorderColor3 = Color3.fromRGB(130, 95, 255)
menuBox.Active = true
menuBox.Draggable = true
menuBox.Parent = sg

local modeLbl = Instance.new("TextLabel")
modeLbl.Size = UDim2.new(1, -54, 0, 20)
modeLbl.Position = UDim2.fromOffset(7, 3)
modeLbl.BackgroundTransparency = 1
modeLbl.Font = Enum.Font.SourceSansBold
modeLbl.TextSize = 13
modeLbl.TextColor3 = Color3.fromRGB(130, 225, 255)
modeLbl.TextXAlignment = Enum.TextXAlignment.Left
modeLbl.TextTruncate = Enum.TextTruncate.AtEnd
modeLbl.Text = "Chế độ: Đang kiểm tra..."
modeLbl.Parent = menuBox

local stageLbl = Instance.new("TextLabel")
stageLbl.Size = UDim2.new(1, -14, 0, 20)
stageLbl.Position = UDim2.fromOffset(7, 24)
stageLbl.BackgroundTransparency = 1
stageLbl.Font = Enum.Font.SourceSansBold
stageLbl.TextSize = 12
stageLbl.TextColor3 = Color3.fromRGB(220, 175, 255)
stageLbl.TextXAlignment = Enum.TextXAlignment.Left
stageLbl.TextTruncate = Enum.TextTruncate.AtEnd
stageLbl.Text = "Màn: Đợi vào trận..."
stageLbl.Parent = menuBox

local actionLbl = Instance.new("TextLabel")
actionLbl.Size = UDim2.new(1, -14, 0, 32)
actionLbl.Position = UDim2.fromOffset(7, 46)
actionLbl.BackgroundTransparency = 1
actionLbl.Font = Enum.Font.SourceSans
actionLbl.TextSize = 12
actionLbl.TextColor3 = Color3.fromRGB(175, 245, 190)
actionLbl.TextXAlignment = Enum.TextXAlignment.Left
actionLbl.TextYAlignment = Enum.TextYAlignment.Top
actionLbl.TextWrapped = true
actionLbl.Text = "Đang làm: Khởi động..."
actionLbl.Parent = menuBox

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.fromOffset(40, 19)
closeBtn.Position = UDim2.new(1, -45, 0, 4)
closeBtn.BackgroundColor3 = Color3.fromRGB(185, 55, 65)
closeBtn.BorderSizePixel = 0
closeBtn.Font = Enum.Font.SourceSansBold
closeBtn.TextSize = 11
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.Text = "Tắt"
closeBtn.Parent = menuBox

local function stopHub()
	active = false
	if sg then
		sg:Destroy()
	end
end
_G.CullingFullHudStop = stopHub
closeBtn.MouseButton1Click:Connect(stopHub)

local function setAction(txt)
	if actionLbl and active then
		actionLbl.Text = "Đang làm: " .. tostring(txt)
	end
end

task.spawn(function()
	while active and sg and sg.Parent do
		pcall(function()
			local money, moneyRaw = getCurrentMoney()
			local wave, maxWave = getCurrentWave()

			if money ~= nil then
				moneyLbl.Text = string.format("Tiền: %s (%s)", tostring(money), tostring(moneyRaw or money))
			else
				moneyLbl.Text = "Tiền: 0 (chưa thấy)"
			end

			if wave ~= nil then
				waveLbl.Text = maxWave ~= nil
					and string.format("Wave: %d/%d", wave, maxWave)
					or string.format("Wave: %d", wave)
			else
				waveLbl.Text = "Wave: Sảnh / Chưa có"
			end
		end)
		task.wait(0.25)
	end
end)

-- ================= 8. VÒNG LẶP ĐIỀU PHỐI CHÍNH =================
task.spawn(function()
	local gate1Passed = false
	local tp2Done = false
	local walkToFinalDone = false
	local isWalkingNow = false
	local lastInteractTick = 0
	local lastStartTick = 0
	local arrivedAt = nil           -- lúc bắt đầu đứng đọc tên ở vị trí 3
	local seenName, seenCount = nil, 0
	local savedName = nil           -- tên đã đọc chắc chắn ở vị trí 3
	local inMatchEnteredAt = nil
	local matchDone = false         -- trận này đã xử lý (đã bật script win / đang tự tắt)
	local playingName = nil
	local winCtx = nil              -- script win đang chạy
	local lobbySince = nil
	local lastError = nil

	local function resetMatch()
		if winCtx then winCtx.dead = true end
		winCtx, playingName, inMatchEnteredAt = nil, nil, nil
		matchDone = false
	end

	while active do
		local ok, err = pcall(function()
			local atLobby = workspace:FindFirstChild("CullingGamesTeleporters") ~= nil
			if atLobby then STATE.playing = nil end

			-- Không ở sảnh: tìm lại tên đã lưu (hoặc màn đang chơi dở nếu vừa chạy lại script)
			local stageName = nil
			if not atLobby and not matchDone then
				stageName = loadStage()
				if not stageName and STATE.playing and STATE.playing.job == game.JobId then
					stageName = STATE.playing.name
				end
			end

			local env = "NO_NAME"
			if atLobby then
				env = "LOBBY"
				modeLbl.Text = "Vị trí: Ở SẢNH"
			elseif matchDone or stageName then
				env = "IN_MATCH"
				modeLbl.Text = "Vị trí: TRONG TRẬN"
			else
				modeLbl.Text = "Vị trí: đang load / chưa rõ màn"
			end

			if env == "LOBBY" then
				-- Đang chạy script win mà thấy sảnh chốc lát: chưa tắt vội
				if winCtx then
					lobbySince = lobbySince or os.clock()
					if os.clock() - lobbySince < CFG.LOBBY_CONFIRM_TIME then return end
				end
				resetMatch()
				stageLbl.Text = savedName and ("Màn đã đọc: " .. savedName) or "Màn: sẽ đọc ở vị trí 3"

				local _, root = getCharacterAndParts()
				if not root then
					setAction("Chờ nhân vật xuất hiện...")
					return
				end

				local distGate1 = (root.Position - CFG.LOBBY_GATE_1).Magnitude
				local distTp2 = (root.Position - CFG.CULLING_TP2_POS).Magnitude
				local distWalkGoal = (root.Position - CFG.CULLING_WALK_POS).Magnitude

				if distWalkGoal <= CFG.ARRIVAL_DIST then
					gate1Passed = true
					tp2Done = true
					walkToFinalDone = true
				elseif distTp2 <= CFG.ARRIVAL_DIST then
					gate1Passed = true
					tp2Done = true
				end

				if not gate1Passed then
					if distGate1 > CFG.ARRIVAL_DIST then
						if lastInteractTick > 0 and distGate1 >= CFG.TELEPORT_AWAY_DIST then
							gate1Passed = true
							tp2Done = false
							walkToFinalDone = false
							setAction("Đã qua cổng 1! Chuẩn bị TP điểm 2...")
							return
						end
						savedName, seenName, arrivedAt = nil, nil, nil
						clearStage() -- bắt đầu lượt mới: bỏ tên cũ (nếu còn)
						setAction(string.format("TP tới cổng 1 (%.1fm)...", distGate1))
						root.CFrame = CFrame.new(CFG.LOBBY_GATE_1)
					else
						local prompt = findNearestPrompt(15)
						if prompt then
							if os.clock() - lastInteractTick >= 2.0 then
								lastInteractTick = os.clock()
								triggerPromptSafe(prompt)
								setAction("Đã bấm Tương tác cổng 1, chờ game TP...")
							end
						else
							setAction("Đang tìm nút Tương tác tại cổng 1...")
						end
					end
				elseif not tp2Done then
					if distTp2 > CFG.ARRIVAL_DIST then
						setAction(string.format("TP tới vị trí 2 mới (%.1fm)...", distTp2))
						root.CFrame = CFrame.new(CFG.CULLING_TP2_POS)
					else
						tp2Done = true
						setAction("Đã tới vị trí 2 mới, chuẩn bị đi bộ...")
					end
				elseif not walkToFinalDone then
					if not isWalkingNow then
						isWalkingNow = true
						task.spawn(function()
							local okWalk = walkToPosition(CFG.CULLING_WALK_POS, setAction, "Đi bộ tới vị trí 2 cũ", function() return active end)
							isWalkingNow = false
							if okWalk then
								walkToFinalDone = true
								setAction("Đã đi bộ tới vị trí 2 cũ!")
							else
								setAction("Chưa tới vị trí 2 cũ, thử đi bộ lại...")
							end
						end)
					end
				else
					-- VỊ TRÍ 3: đọc tên màn -> lưu lại -> rồi mới gửi lệnh bắt đầu
					arrivedAt = arrivedAt or os.clock()
					local names = readStageNames()
					if #names == 1 then
						if names[1] ~= seenName then seenName, seenCount = names[1], 0 end
						seenCount = seenCount + 1
						savedName = seenCount >= CFG.NAME_CONFIRM_READS and seenName or nil
					elseif #names > 1 then
						savedName = nil -- nhiều tên cùng hiện: chưa chắc nên chưa bắt đầu
					end

					if not savedName then
						if #names > 1 then
							setAction("Menu hiện nhiều tên, đang chờ: " .. table.concat(names, " | "))
						elseif #names == 1 then
							setAction("Thấy '" .. names[1] .. "', đang xác nhận...")
						elseif os.clock() - arrivedAt >= CFG.NAME_TIMEOUT then
							setAction("Chưa thấy tên màn -> về vị trí 2 đi lại...")
							root.CFrame = CFrame.new(CFG.CULLING_TP2_POS)
							walkToFinalDone, arrivedAt = false, nil
						else
							setAction("Đang đọc tên màn trên menu...")
						end
						return
					end

					if os.clock() - lastStartTick >= CFG.START_RETRY_DELAY then
						lastStartTick = os.clock()
						saveStage(savedName) -- lưu TRƯỚC khi gửi lệnh bắt đầu
						setAction("Đã lưu '" .. savedName .. "' -> gửi TryToStart + Start...")
						local fired = fireStartRemotes()
						setAction(fired
							and ("Đã lưu '" .. savedName .. "' + gửi lệnh bắt đầu, đợi vào trận...")
							or "Chờ thang máy / remote Bắt đầu sẵn sàng...")
					end
				end

			elseif env == "IN_MATCH" then
				lobbySince = nil
				gate1Passed, tp2Done, walkToFinalDone, isWalkingNow = false, false, false, false
				lastInteractTick = 0
				arrivedAt, seenName, savedName = nil, nil, nil

				if matchDone then
					stageLbl.Text = string.format("Màn: %s | Mạng: %s", tostring(playingName), tostring(getLives() or "?"))
					return
				end

				inMatchEnteredAt = inMatchEnteredAt or os.clock()
				stageLbl.Text = "Màn: " .. stageName
				if os.clock() - inMatchEnteredAt < CFG.MATCH_SCAN_DELAY then
					setAction("Đã vào trận (" .. stageName .. "), đợi ổn định...")
					return
				end

				matchDone, playingName = true, stageName
				local plan = STAGE_PLANS[stageKey(stageName)]
				if plan then
					STATE.playing = { job = game.JobId, name = stageName } -- để chạy lại script giữa trận vẫn làm tiếp
					setAction(string.format("%s -> Bật script win %s", stageName, plan.tag))
					winCtx = startWinPlan(plan, setAction)
					clearStage() -- đã bật script thì xoá tên đã lưu, làn sau không nhầm
				else
					clearStage()
					warn("[Culling] Không có script win cho màn: " .. stageName)
					setAction(string.format("Màn '%s' không có script win -> Tự tắt script...", stageName))
					task.delay(CFG.SHUTDOWN_DELAY, stopHub)
				end

			else
				lobbySince, inMatchEnteredAt = nil, nil
				setAction("Chưa có tên màn đã lưu (đang load, hoặc hãy chạy script từ sảnh)")
			end
		end)

		if not ok and tostring(err) ~= lastError then
			lastError = tostring(err)
			warn("[Culling] Lỗi vòng lặp: " .. lastError)
		end

		task.wait(CFG.LOOP_TICK)
	end
end)
