# Steal a Boba — Studio <-> Rojo Asset Contract

Rojo (`src/`) owns 100% of scripts and UI. Studio MCP (`.rbxl`) owns 3D models, map geometry, Lighting, Animations, and SFX. Both sides obey these exact paths and attributes.

## Workspace Hierarchy
- `Workspace.Map.SafeZone` — Cafe Plaza ground, `SafeZoneLine` part (Attribute `SafeZoneZ: number` marking the runway boundary).
- `Workspace.Map.Bases` — Models named `Base_1` .. `Base_8`. Each contains:
  - `SpawnPoint` (`BasePart`)
  - `CollectZone` (`BasePart`, bright green pad)
  - `OwnerSign` (`BasePart` with `SurfaceGui` or `BillboardGui`)
  - `Pedestals` (`Folder` containing `Pedestal_1` .. `Pedestal_10`, each with `SlotAnchor` `BasePart` at `Y` flush to top)
- `Workspace.Map.Booths` — `SellBooth`, `TreadmillZone`, `BobaShakerBooth`, `GearBooth`.
- `Workspace.Map.Runway` — Folder containing `Zone1_MilkTea`, `Zone2_Matcha`, `Zone3_Taro`, `Zone4_BrownSugar`, `Zone5_MidnightGalaxy`. Each zone folder contains:
  - `Floor` (`BasePart` or `Model` with Attribute `ZoneIndex: 1..5`)
  - `SpawnPads` (`Folder` of `BasePart` pads)
  - `PatrolWaypoints` (`Folder` of `Part` waypoints `WP_1`, `WP_2`, ...)
- `Workspace.Runtime` — Server-managed folder for spawned `ActiveBobas` and `ActiveBaristas` (cleared/rebuilt by Rojo server scripts).

## ReplicatedStorage.Assets Hierarchy
- `ReplicatedStorage.Assets.Bobas.<BobaId>` (`Model` with `PrimaryPart` set, bottom pivot `Y = 0`):
  - Attributes: `BobaId: string`, `CarryOffset: Vector3` (default `0, 2.8, 0`)
  - Starter IDs: `classic_milk_tea`, `matcha_latte`, `taro_pearl`, `brown_sugar_tiger`, `midnight_galaxy`
- `ReplicatedStorage.Assets.Baristas.<ZoneId>` (`Model` with `Humanoid`, `HumanoidRootPart`, `PrimaryPart = HumanoidRootPart`):
  - Starter ID: `Zone1_MilkTea` (pilot), then `Zone2_Matcha` .. `Zone5_MidnightGalaxy` cloned from pilot rig.
- `ReplicatedStorage.Assets.VFX` — `RarityAura_Common`, `RarityAura_Rare`, `RarityAura_Epic`, `RarityAura_Legendary`, `RarityAura_Mythic`, `RarityAura_Secret`, `Mutation_Gold`, `Mutation_Diamond`, `Mutation_Rainbow`, `Mutation_Galaxy`.
- `ReplicatedStorage.Assets.Tools` — `BobaStrawBat`, `TapiocaTrap`.

## Fallback Rule
If a 3D asset is missing in `ReplicatedStorage.Assets` during early playtesting, Rojo code creates a clean labeled placeholder so the game is always 100% playable, and automatically swaps in the real Studio model the moment it exists at the contract path.
