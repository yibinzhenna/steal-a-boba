# Studio MCP Prompt 01 — Pilot-of-1 (Style Proof)

Paste this into **Claude Code** (using **Claude Opus 5.6**) on your laptop with Roblox Studio open and Studio MCP enabled:

> Read `docs/STYLE_BIBLE.md` and `docs/ASSET_CONTRACT.md` first and obey every anti-slop rule strictly.
>
> This is our **Pilot-of-1 visual proof** inside the currently open Studio place (`steal-a-boba.rbxl`). Do NOT batch-generate all 5 zones or 25 cups yet. Build ONLY:
> 1. **Locked Lighting Preset** (`Lighting`): bright saturated daytime skybox, soft shadows, subtle `BloomEffect` (`Intensity = 0.35`, `Threshold = 1.2`), warm `ColorCorrectionEffect` (`Saturation = 0.15`), zero muddy fog.
> 2. **1 Hero Boba Cup** at `ReplicatedStorage.Assets.Bobas.classic_milk_tea`: chunky tapered glossy translucent cup (`3.2` studs tall, bottom pivot flush `Y = 0`, `PrimaryPart` set), chunky domed lid, fat angled straw, visible dark tapioca pearls inside, bold cute face decal on front. Keep mesh/parts ultra-clean (`<5,000` tris).
> 3. **1 Hero Angry Barista** at `ReplicatedStorage.Assets.Baristas.Zone1_MilkTea`: chunky blocky R15 Roblox rig (`1.25x` scale) with warm tan/brown cafe apron + front pocket, oversized barista visor, chunky boba shaker weapon in right hand, bold angry-eyebrow face decal. No skinny limbs, no realistic uncanny head, no neon body.
> 4. **Clean Checkered Blockout Sample** in `Workspace.Map`: Safe Zone Cafe Plaza front strip with `Base_1` (green `CollectZone` pad + 6 clean pedestals + `OwnerSign`) + `SafeZoneLine` + `Zone1_MilkTea` checkered studded runway strip with 3 `SpawnPads` and 4 `PatrolWaypoints`.
> 5. **Mandatory Verification:** Place a standard R15 dummy next to `classic_milk_tea` and `Zone1_MilkTea` on the plaza, capture **3 viewport screenshots** (front close-up for scale, 3/4 angle, and 80-stud gameplay distance), and report polycounts + any visual defects.
