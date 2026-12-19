--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local MARKER_FOLDER_NAME = "MissionMarkers"
local GUIDE_FOLDER_NAME = "RoadToFameMissionGuides"
local REMOTE_FOLDER_NAME = "RoadToFameRemotes"
local STATE_EVENT_NAME = "MissionStateUpdated"
local STATE_FUNCTION_NAME = "GetMissionState"
local DEFAULT_REWARD = 100
local TRAIL_SPACING = 14
local MAX_TRAIL_DOTS = 28
local TRAIL_REFRESH_SECONDS = 1

type PlayerMissionState = {
	completed: {[BasePart]: boolean},
	activeMission: BasePart?,
	lastCompletionAt: number,
	guideFolder: Folder?,
	beacon: Part?,
	trailFolder: Folder?,
}

type MissionPayload = {
	missionName: string?,
	missionIndex: number,
	missionCount: number,
	missionPosition: Vector3?,
	reward: number?,
	fame: number,
	complete: boolean,
}

local function getOrCreateFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing then
		if not existing:IsA("Folder") then
			error(string.format("%s must be a Folder", existing:GetFullName()))
		end
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local markerFolder = getOrCreateFolder(Workspace, MARKER_FOLDER_NAME)
local guideRoot = getOrCreateFolder(Workspace, GUIDE_FOLDER_NAME)
local remoteFolder = getOrCreateFolder(ReplicatedStorage, REMOTE_FOLDER_NAME)

local stateEvent = remoteFolder:FindFirstChild(STATE_EVENT_NAME)
if stateEvent and not stateEvent:IsA("RemoteEvent") then
	error(string.format("%s must be a RemoteEvent", stateEvent:GetFullName()))
end
if not stateEvent then
	stateEvent = Instance.new("RemoteEvent")
	stateEvent.Name = STATE_EVENT_NAME
	stateEvent.Parent = remoteFolder
end
local missionStateEvent = stateEvent :: RemoteEvent

local stateFunction = remoteFolder:FindFirstChild(STATE_FUNCTION_NAME)
if stateFunction and not stateFunction:IsA("RemoteFunction") then
	error(string.format("%s must be a RemoteFunction", stateFunction:GetFullName()))
end
if not stateFunction then
	stateFunction = Instance.new("RemoteFunction")
	stateFunction.Name = STATE_FUNCTION_NAME
	stateFunction.Parent = remoteFolder
end
local getMissionStateFunction = stateFunction :: RemoteFunction

local missions: {BasePart} = {}
local playerStates: {[Player]: PlayerMissionState} = {}
local touchConnections: {[BasePart]: RBXScriptConnection} = {}
local refreshQueued = false

local function getDisplayName(marker: BasePart): string
	local displayName = marker:GetAttribute("DisplayName")
	if typeof(displayName) == "string" and displayName ~= "" then
		return displayName
	end
	return marker.Name
end

local function getMissionOrder(marker: BasePart): number
	local order = marker:GetAttribute("Order")
	if typeof(order) == "number" then
		return order
	end
	return math.huge
end

local function createFallbackMissions()
	local origin = Vector3.zero
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("SpawnLocation") then
			origin = descendant.Position
			break
		end
	end

	local fallbackData = {
		{name = "First Photo Shoot", position = Vector3.new(0, 0, -80)},
		{name = "Studio Call", position = Vector3.new(90, 0, -155)},
		{name = "Red Carpet Arrival", position = Vector3.new(-90, 0, -220)},
	}

	for index, data in fallbackData do
		local marker = Instance.new("Part")
		marker.Name = string.format("FallbackMission%02d", index)
		marker.Size = Vector3.new(8, 1, 8)
		marker.Position = origin + data.position
		marker.Anchored = true
		marker.Transparency = 1
		marker.CanCollide = false
		marker.CanTouch = true
		marker.CanQuery = false
		marker:SetAttribute("Order", index)
		marker:SetAttribute("DisplayName", data.name)
		marker:SetAttribute("Reward", DEFAULT_REWARD)
		marker:SetAttribute("IsRoadToFameFallback", true)
		marker.Parent = markerFolder
	end
end

local function getCharacterRoot(character: Model?): BasePart?
	if not character then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function getFame(player: Player): number
	local fame = player:GetAttribute("Fame")
	if typeof(fame) == "number" then
		return fame
	end
	local leaderstats = player:FindFirstChild("leaderstats")
	local fameValue = if leaderstats and leaderstats:IsA("Folder") then leaderstats:FindFirstChild("Fame") else nil
	if fameValue and fameValue:IsA("IntValue") then
		return fameValue.Value
	end
	return 0
end

local function setFame(player: Player, value: number)
	player:SetAttribute("Fame", value)

	local leaderstats = player:FindFirstChild("leaderstats")
	if leaderstats and not leaderstats:IsA("Folder") then
		warn(string.format("%s has a non-Folder leaderstats child; Fame is stored as a player attribute", player.Name))
		return
	end
	if not leaderstats then
		local folder = Instance.new("Folder")
		folder.Name = "leaderstats"
		folder.Parent = player
		leaderstats = folder
	end

	local fameValue = leaderstats:FindFirstChild("Fame")
	if fameValue and not fameValue:IsA("IntValue") then
		warn(string.format("%s has a non-IntValue leaderstats.Fame child", player.Name))
		return
	end
	if not fameValue then
		local valueObject = Instance.new("IntValue")
		valueObject.Name = "Fame"
		valueObject.Parent = leaderstats
		fameValue = valueObject
	end
	(fameValue :: IntValue).Value = value
end

local function getPayload(state: PlayerMissionState): MissionPayload
	local marker = state.activeMission
	local markerIndex = 0
	if marker then
		for index, candidate in missions do
			if candidate == marker then
				markerIndex = index
				break
			end
		end
	end

	local reward: number? = nil
	if marker then
		local rawReward = marker:GetAttribute("Reward")
		reward = if typeof(rawReward) == "number" then rawReward else DEFAULT_REWARD
	end
	return {
		missionName = if marker then getDisplayName(marker) else nil,
		missionIndex = markerIndex,
		missionCount = #missions,
		missionPosition = if marker then marker.Position else nil,
		reward = reward,
		fame = 0,
		complete = marker == nil and #missions > 0,
	}
end

local function updateBeacon(player: Player, state: PlayerMissionState, marker: BasePart)
	if not state.guideFolder then
		local guideFolder = Instance.new("Folder")
		guideFolder.Name = "Player_" .. tostring(player.UserId)
		guideFolder.Parent = guideRoot
		state.guideFolder = guideFolder

		local trailFolder = Instance.new("Folder")
		trailFolder.Name = "GroundTrail"
		trailFolder.Parent = guideFolder
		state.trailFolder = trailFolder

		local beacon = Instance.new("Part")
		beacon.Name = "GoldMissionBeacon"
		beacon.Shape = Enum.PartType.Ball
		beacon.Size = Vector3.new(3, 3, 3)
		beacon.Material = Enum.Material.Neon
		beacon.Color = Color3.fromRGB(255, 190, 45)
		beacon.Anchored = true
		beacon.CanCollide = false
		beacon.CanTouch = false
		beacon.CanQuery = false
		beacon.Parent = guideFolder
		state.beacon = beacon

		local light = Instance.new("PointLight")
		light.Color = beacon.Color
		light.Brightness = 2
		light.Range = 18
		light.Parent = beacon

		local billboard = Instance.new("BillboardGui")
		billboard.Name = "MissionName"
		billboard.Adornee = beacon
		billboard.Size = UDim2.fromOffset(210, 38)
		billboard.StudsOffset = Vector3.new(0, 2.5, 0)
		billboard.AlwaysOnTop = true
		billboard.Parent = beacon

		local label = Instance.new("TextLabel")
		label.Name = "Label"
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextColor3 = Color3.fromRGB(255, 230, 160)
		label.TextStrokeTransparency = 0.35
		label.Font = Enum.Font.GothamBold
		label.TextScaled = true
		label.Parent = billboard
	end

	local beacon = state.beacon
	if beacon then
		beacon.Position = marker.Position + Vector3.new(0, 7, 0)
		local billboard = beacon:FindFirstChild("MissionName")
		local label = billboard and billboard:FindFirstChild("Label")
		if label and label:IsA("TextLabel") then
			label.Text = getDisplayName(marker)
		end
	end
end

local function updateGroundTrail(player: Player, state: PlayerMissionState)
	local marker = state.activeMission
	local character = player.Character
	local root = getCharacterRoot(character)
	local trailFolder = state.trailFolder
	if not marker or not root or not character or not trailFolder then
		if trailFolder then
			trailFolder:ClearAllChildren()
		end
		return
	end

	local from = root.Position
	local to = marker.Position
	local offset = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local distance = offset.Magnitude
	local dotCount = math.min(MAX_TRAIL_DOTS, math.max(1, math.floor(distance / TRAIL_SPACING)))

	local excluded: {Instance} = {character}
	if state.guideFolder then
		table.insert(excluded, state.guideFolder)
	end
	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Exclude
	raycastParams.FilterDescendantsInstances = excluded

	for index = 1, dotCount do
		local alpha = index / (dotCount + 1)
		local sample = from + offset * alpha
		local rayOrigin = Vector3.new(sample.X, math.max(from.Y, to.Y) + 60, sample.Z)
		local ground = Workspace:Raycast(rayOrigin, Vector3.new(0, -180, 0), raycastParams)

		local dot = trailFolder:FindFirstChild(string.format("Dot_%02d", index))
		if not dot then
			local newDot = Instance.new("Part")
			newDot.Name = string.format("Dot_%02d", index)
			newDot.Shape = Enum.PartType.Ball
			newDot.Size = Vector3.new(0.65, 0.65, 0.65)
			newDot.Material = Enum.Material.Neon
			newDot.Color = Color3.fromRGB(255, 205, 70)
			newDot.Anchored = true
			newDot.CanCollide = false
			newDot.CanTouch = false
			newDot.CanQuery = false
			newDot.Parent = trailFolder
			dot = newDot
		end

		if dot:IsA("BasePart") then
			dot.Position = if ground then ground.Position + Vector3.new(0, 0.45, 0) else sample
		end
	end

	for _, child in trailFolder:GetChildren() do
		local dotIndex = tonumber(string.match(child.Name, "^Dot_(%d+)$"))
		if not dotIndex or dotIndex > dotCount then
			child:Destroy()
		end
	end
end

local function sendPlayerState(player: Player, state: PlayerMissionState)
	local payload = getPayload(state)
	payload.fame = getFame(player)
	missionStateEvent:FireClient(player, payload)

	if state.activeMission then
		updateBeacon(player, state, state.activeMission)
	else
		if state.guideFolder then
			state.guideFolder:Destroy()
		end
		state.guideFolder = nil
		state.beacon = nil
		state.trailFolder = nil
	end
	updateGroundTrail(player, state)
end

local function selectNextMission(state: PlayerMissionState)
	if state.activeMission and not state.completed[state.activeMission] then
		for _, marker in missions do
			if marker == state.activeMission then
				return
			end
		end
	end

	state.activeMission = nil
	for _, marker in missions do
		if not state.completed[marker] then
			state.activeMission = marker
			return
		end
	end
end

local function handleMissionTouch(marker: BasePart, hit: BasePart)
	local character = hit:FindFirstAncestorOfClass("Model")
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end

	local player = Players:GetPlayerFromCharacter(character)
	local state = if player then playerStates[player] else nil
	if not player or not state or state.activeMission ~= marker then
		return
	end
	local now = os.clock()
	if now - state.lastCompletionAt < 1 then
		return
	end
	local root = getCharacterRoot(character)
	if not root or (root.Position - marker.Position).Magnitude > 16 then
		return
	end

	state.lastCompletionAt = now
	state.completed[marker] = true
	state.activeMission = nil

	local reward = marker:GetAttribute("Reward")
	if typeof(reward) ~= "number" then
		reward = DEFAULT_REWARD
	end
	setFame(player, getFame(player) + math.max(0, math.floor(reward)))
	selectNextMission(state)
	sendPlayerState(player, state)
end

local function refreshMissions()
	local authoredMarkers = {}
	local hasFallback = false
	for _, child in markerFolder:GetChildren() do
		if child:IsA("BasePart") and child:GetAttribute("IsRoadToFameFallback") ~= true then
			table.insert(authoredMarkers, child)
		elseif child:IsA("BasePart") and child:GetAttribute("IsRoadToFameFallback") == true then
			hasFallback = true
		end
	end

	if #authoredMarkers > 0 then
		for _, child in markerFolder:GetChildren() do
			if child:IsA("BasePart") and child:GetAttribute("IsRoadToFameFallback") == true then
				child:Destroy()
			end
		end
	elseif not hasFallback then
		createFallbackMissions()
	end

	local updatedMissions: {BasePart} = {}
	for _, child in markerFolder:GetChildren() do
		if child:IsA("BasePart") then
			table.insert(updatedMissions, child)
		end
	end
	table.sort(updatedMissions, function(left, right)
		local leftOrder = getMissionOrder(left)
		local rightOrder = getMissionOrder(right)
		if leftOrder == rightOrder then
			return left.Name < right.Name
		end
		return leftOrder < rightOrder
	end)
	missions = updatedMissions

	local missionSet: {[BasePart]: boolean} = {}
	for _, marker in missions do
		missionSet[marker] = true
		if not touchConnections[marker] then
			touchConnections[marker] = marker.Touched:Connect(function(hit)
				handleMissionTouch(marker, hit)
			end)
		end
	end
	for marker, connection in touchConnections do
		if not missionSet[marker] then
			connection:Disconnect()
			touchConnections[marker] = nil
		end
	end

	for player, state in playerStates do
		selectNextMission(state)
		sendPlayerState(player, state)
	end
end

local function queueMissionRefresh()
	if refreshQueued then
		return
	end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		refreshMissions()
	end)
end

local function initializePlayer(player: Player)
	if playerStates[player] then
		return
	end

	local state: PlayerMissionState = {
		completed = {},
		activeMission = nil,
		lastCompletionAt = 0,
		guideFolder = nil,
		beacon = nil,
		trailFolder = nil,
	}
	playerStates[player] = state
	setFame(player, getFame(player))
	selectNextMission(state)
	sendPlayerState(player, state)

	player.CharacterAdded:Connect(function()
		task.wait(0.5)
		local currentState = playerStates[player]
		if currentState then
			sendPlayerState(player, currentState)
		end
	end)
end

markerFolder.ChildAdded:Connect(queueMissionRefresh)
markerFolder.ChildRemoved:Connect(queueMissionRefresh)
getMissionStateFunction.OnServerInvoke = function(player: Player)
	local state = playerStates[player]
	if not state then
		return nil
	end
	local payload = getPayload(state)
	payload.fame = getFame(player)
	return payload
end

Players.PlayerAdded:Connect(initializePlayer)
Players.PlayerRemoving:Connect(function(player)
	local state = playerStates[player]
	if state and state.guideFolder then
		state.guideFolder:Destroy()
	end
	playerStates[player] = nil
end)

refreshMissions()
for _, player in Players:GetPlayers() do
	initializePlayer(player)
end

task.spawn(function()
	while true do
		task.wait(TRAIL_REFRESH_SECONDS)
		for player, state in playerStates do
			updateGroundTrail(player, state)
		end
	end
end)
