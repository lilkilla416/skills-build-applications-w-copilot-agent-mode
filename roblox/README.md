# Road to Fame: first playable slice

This folder contains a server-owned ordered mission loop and a client minimap navigator for Roblox Studio. No external packages are required.

## Install in Studio

1. Create a `MissionService` **Script** under `ServerScriptService` and paste in `ServerScriptService/MissionService.server.lua`.
2. Create a `MinimapNavigator` **LocalScript** under `StarterPlayer > StarterPlayerScripts` and paste in `StarterPlayer/StarterPlayerScripts/MinimapNavigator.client.lua`.
3. Add a `Folder` named `MissionMarkers` directly under `Workspace`. Add one anchored `BasePart` per mission as a direct child; place each part where players should arrive. The parts may be invisible and non-collidable, but keep `CanTouch` enabled.
4. Set each marker's numeric `Order` attribute (starting at 1). Optional attributes: `DisplayName` (string) and `Reward` (number of Fame points). Equal or missing order values are sorted by part name.
5. Press **Play**. If `Workspace.MissionMarkers` has no mission parts, the server creates three starter missions near the first `SpawnLocation` (or world origin). Adding authored markers later replaces those fallback markers.

The server creates the replicated remotes, awards each mission's Fame once per player, and exposes Fame as both a player attribute and `leaderstats.Fame`. Each player's active target gets a gold 3D beacon and a server-updated dotted ground trail. The circular, camera-oriented minimap draws a PathfindingService route, shows a north marker and range rings, and clamps distant mission markers to the map edge. Press **M** to toggle the navigator. ETA uses horizontal character speed, with a 55-stud/second driving-speed baseline when nearly stationary; distance and speed use Roblox studs and seconds.

For a navigable route, build walkable ground between spawn and markers so Roblox can generate a navmesh. When testing the touch triggers, the player character must physically reach the active marker.
