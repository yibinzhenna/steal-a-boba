# Steal a Boba — Style Bible & Anti-Slop Guardrails

**Target Aesthetic:** Elevated chunky classic Roblox ("toy-like, bright, readable at 100 studs, 60 FPS on mobile").
**Visual References:** `/workspace/art-references/steal-a-boba/` (*Steal An Egg* runway & clean HUD, *Steal a Brainrot* Rebirth/Index modals & base polish, *Steal an Anime Pack* Safe Zone booths & Rush Hour billboard).

## 1. Core Loop (Option A — Runway Heist)
- **Safe Zone Cafe Plaza:** 6–8 side-by-side Player Cafe Bases (**always safe** — no base-locking raids), Sell Counter, Speed Treadmills, Boba Shaker (Fuse/Mutate), and Gear Booth.
- **5-Zone Checkered Boba Runway:**
  1. `Zone1_MilkTea` — Warm cream & caramel checkered studs (Common / Rare)
  2. `Zone2_Matcha` — Bright matcha green checkered studs (Epic)
  3. `Zone3_Taro` — Pastel taro/ube purple checkered studs (Legendary)
  4. `Zone4_BrownSugar` — Golden amber checkered studs (Mythic)
  5. `Zone5_MidnightGalaxy` — Deep indigo & subtle neon trim checkered studs (Secret)
- **Tension:** Outrun patrolling **Angry Baristas** (faster & taller in deeper zones) + **mid-run PvP Boba Straw Bat intercepts** on the runway before the carrier crosses back over the `SAFE ZONE` shield line.

## 2. Locked Proportions & Silhouettes
- **Angry Baristas:**
  - Chunky blocky Roblox rig (`R15` or `R6` blocky proportions — never skinny limbs or uncanny realistic humans).
  - Scale escalates by zone (`1.2x`, `1.3x`, `1.4x`, `1.5x`, `1.6x`) so danger reads from 100 studs away.
  - Required signature silhouette: zone-colored cafe apron with front pocket, oversized barista visor/cap, chunky signature weapon in right hand (giant boba shaker / espresso tamper), bold angry-eyebrow face decal.
- **Boba Cups:**
  - Height `2.8–3.5` studs (`1.6x` for Jumbo mutation), bottom-center pivot flush at `Y = 0`.
  - Required signature silhouette: tapered glossy translucent cup, chunky dome or flat sealed lid, fat angled straw, visible chunky tapioca pearls/toppings inside, bold cute face decal on front.

## 3. Hard Anti-Slop Banlist (MANDATORY)
1. **Pilot-of-1 Gate:** Never batch-generate 5 Baristas or 25 Boba cups before 1 Hero Pilot passes 3-angle screenshot QC (front close-up next to standard R15 dummy, 3/4 view, 80-stud gameplay distance).
2. **No Neon Vomit:** `Material.Neon` ONLY on rarity halos, mutation sparkles, and sign trim — never whole walls, floors, or character bodies.
3. **No Sloppy Part-Stacking or Floating Props:** Every `MeshPart` `< 5,000` tris, `PrimaryPart` set, pivot at `Y = 0`, zero Z-fighting, zero clipping.
4. **No Fake Luau Frame Illustrations:** Use 3D `ViewportFrame` renders or approved art for icons — never draw cups/weapons/coins out of stacked UI `Frame` rectangles.
5. **Locked Lighting Preset:** Bright blue daytime skybox, soft shadows, subtle `Bloom` (`Intensity <= 0.4`), warm saturated `ColorCorrection`. Individual tasks must NEVER randomly alter `Lighting`.
6. **100-Stud Readability:** Every collectible's rarity and every Barista's threat must read clearly at 100 studs on a phone screen.

## 4. UI Style (Steal An Egg + Brainrot Cleanliness)
- **HUD:** Left vertical stack of 4 chunky thick-black-outlined buttons (`Shop` green, `Index` sky-blue, `Rebirth` gold, `Codes` slate). Bottom-left: Speed shoe over Cash + `+$X/s`. Bottom-center: 2–3 slot hotbar (`Boba Straw Bat`, `Tapioca Trap`). Bottom-right: single `Rush Hour` countdown pill. Top-center: 1-line tutorial banner (hides after first deposit).
- **Modals:** Glossy studded header bar with diagonal sheen + thick black `UIStroke` outlines (`3–4px`) + crisp bold white outlined text (`FredokaOne` / `GothamBlack`).
- **Monetization Rule:** Zero Robux prices, GamePasses, or Developer Products unless explicitly approved by yibin.
