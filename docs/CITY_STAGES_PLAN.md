# Steal a Boba city stages

Design proposal for `yibinzhenna/steal-a-boba`. The ordered city and drink list is approved. Wall prices, the final rebirth requirement, the Index transition and the runtime changes below are proposals. The vault mirror's *Saving progress*, *Dec 30 runway*, *Boba Catalog and Economy* and *Grok Supervisor Handoff* sections describe the shipped behavior. For geometry and Studio children, use the vault's newer uniform-runway contract alongside the repo's [Style Bible](STYLE_BIBLE.md) and [Asset Contract](ASSET_CONTRACT.md). The repository contains the scripts and fallback geometry. The Studio place contains the authored runway.

## 1. Data model and five-zone audit

### Stage contract

- Add `cityName: string` and `drinkName: string` to `BobaCatalog.Zone`. Its dense, one-based `index` is the persistent stage position. Add `trapChargePrice` and `requiredRebirth` to the same row as `unlockCost`, speeds, scale and color. Derive rarity eligibility from the lineup or validate the row's rarity bands against it. Use `cityName` for navigation and `drinkName` for the signature. Keep `name` as the display alias for existing consumers during the transition.
- Studio authors `Workspace.Map.Runway.<zoneId>` as a Folder with `CityName = cityName`, `DrinkName = drinkName`, and `StageIndex = index`. Validate the attributes and folder key against the catalog. Use the catalog for game rules. Preserve `Floor` (Part or Model, existing `ZoneIndex`), `SpawnPads` (BaseParts), `NestSpot` (one BasePart), `PatrolWaypoints` (`WP_1` etc.), `SpeedSign.Board.SpeedLabel`, and `CoinWall.Barrier`, `Visual` and `PriceBoard.SurfaceGui.PriceLabel` on paid stages. The free entry has no barrier. Use `StageIndex` on the stage Folder and retain `ZoneIndex` on the Floor and CoinWall. The server writes wall `ZoneIndex`, `UnlockCost` and the proposed `RequiredRebirth`. The client continues sending `UnlockZone { zoneIndex }`.
- Stage IDs for positions already present in the map stay byte-for-byte as listed in the economy table. Their suffixes are historical. New IDs use `Zone<StageIndex>_<SignatureDrinkPascalCase>`. Treat the full ID as opaque. Never parse a suffix for a drink or infer a position in gameplay from a name. Resolve by ID with `getZone` and by position with the dense array. Reuse the same ID for `Assets.Baristas.<zoneId>`, natural spawn grouping, origin matching and lookup of authored zones.
- An immutable shared geometry description supplies the uniform dimensions, pad offsets and wall fronts from the safe boundary. Production uses the authored floor extents and validates the continuous strip against that description. Publish the final edge and safe boundary as small server-authored map metadata available even when the far stage is streamed out. Stage-local nodes can stream independently. A standalone Rojo build creates contract-compatible placeholders at the same positions. In a partially authored place, a missing paid gate is a contract error. Report it and fail closed for entry or grabs past that stage until its fallback or authored gate exists.
- Keep the checkered studded runway and use chunky silhouettes, apron/visor/threat cues, cup faces and restrained sign trim from the Style Bible. Suggested visual cues by city in stage order are cream and caramel, warm honey, matcha green, coffee and condensed-milk cream, taro purple, amber, cheese-foam ivory, pomelo and mango, strawberry/matcha, lychee-pink/oolong, sunset/sesame, and indigo with restrained trim. Claude owns the Riverside and San Gabriel Studio pilots. Review a hero cup beside the standard dummy and the zone at phone gameplay distance before batching art. Keep the locked Lighting preset.

### Runtime and shared audit

Line references are to the current checkout. A fixed stage used to test a named scenario should stay an explicit fixture. A fixed stage used as a stand-in for the end, a capability, or an out-of-range index must follow the catalog.

| Current locations | Assumption or dependency | Implementation |
| --- | --- | --- |
| `src/shared/BobaCatalog.luau:5–14,49–105,107–130,185–209,235–240,376` | Five authored rows, positional cup assignments and ID/group maps. `name` describes the old drink. | Keep dense indices and ID lookups. Author cities and the roster against zone IDs and validate uniqueness, continuity and rarity bands. |
| `src/shared/GearCatalog.luau:48,96–106`; `src/server/GearService.luau:282`; `src/client/GearModal.luau:132` | Five trap prices. Any larger unlock silently gets the starter price. Both purchase and label consume the lookup. | Keep a single lookup over stage rows. Resolve invalid input explicitly at the profile boundary. Trap quantity and cooldown are existing mechanics independent of the number of stages. |
| `src/server/DataService.luau:18,23,77,98,110–113,121–122,178–179,217–231,261,324–329,357–367` | Saves store a numeric frontier. Range already follows catalog count but sanitizing before migration would admit the wrong values. Missing frontier infers from the current cup-to-zone lookup. | Migrate against the frozen old mapping first. Validate current-format data against the current catalog. Keep save key, IDs and session locking. |
| `src/server/PlayerStateService.luau:46,71,163,215,231–250,265–274,288–310,332–346,432,444,467–468`; `src/shared/BobaCatalog.luau:349–366` | Progress defaults to the entry stage. Index completion requires exactly two cups and `math.min(#completed, 5) / 10`. All income and snapshots consume the derived result. | One nonempty-set evaluator over live cup IDs, one shared income formula, and one migration-aware bonus used online, offline, in storage and in Rebirth preview. |
| `src/server/AssetFallback.luau:10,82–104,175–223,232–243,280–300,333–335` | Iterates zones safely but generates short, narrow floors, two centered pads and no `NestSpot`, `SpeedSign` or paid wall. Looks up rigs by exact ID. | Generate missing contract children from uniform geometry with four nest pads, keep authored objects, stamp and validate stage metadata and generate paid walls before gameplay initialization. Keep map names stable. |
| `src/server/CoinWallService.luau:20–44,57–99,107–138,147–158`; `src/server/Bootstrap.server.luau:61,231`; `src/shared/Remotes.luau:18` | Catalog loops are unbounded by five, but absent walls are skipped and make a stage grabbable. Purchases test cash, proximity, adjacency and side; success copy uses the old name. | Resolve exactly the next paid stage, validate the physical barrier and required tier before charging, and use the city label. Enforce the same frontier on pushback and grabs. Keep wall authority on the server and preserve the remote shape. |
| `src/server/RunwayService.luau:101–108,155–176,204–217,526–545,657–719,738–796,922–952,1306–1356,1370–1411,1426–1490,1710–1728,1751–1771,1790–1827` | Stage IDs key picks, models, lock checks and hold cues; initialization already loops the catalog. Drop/return preserves runtime pad provenance but catalog identity supplies gate eligibility. Per-zone population and pad occupancy scan global pickups. Return validation measures from Safe Zone. | Route lookup and geometry through the stage registry. Preserve the catalog stage as entitlement and guard owner through drop/regrab. Track the actual pad or floor separately. Use per-pad occupancy, per-stage population/holds, and direct ordered-floor lookup for in-bounds runway drops. Preserve existing spawn and drop behavior. |
| `src/server/BaristaAIService.luau:20–21,70–76,116–141,244–279,525–623,798–832,850–854,893–941,1094–1104` | Exact zone/template names and `originZoneId` route chase; missing origin uses floor bounds. Home resolves nest or waypoint. Capabilities receive numerical index. Extents usually derive from floors but the no-floor dash fallback ends at `boundary + 880`. | Use validated stage IDs and one resolved map layout, derive capabilities from the stage's configured difficulty, and derive extents even in fallback-only places. Preserve return to the single nest and use a direct stage-to-guard lookup. |
| `src/server/BaristaDash.luau:4–5,41–44`; `src/server/BaristaThrow.luau:4–5,115–118` | Dash is bounded to zones 3–5 and throw to 4–5. | Pass capabilities from the stage policy. Remove both numeric ranges. |
| `src/client/WeatherController.luau:113–133`; `src/shared/EventCatalog.luau:5–18,19–82`; `src/server/EventService.luau:112–117` | Weather is already global; rainbow uses catalog last ID but falls back to obsolete Z=520 if its floor is unavailable. | Resolve the far edge from replicated geometry metadata and retain the authored rainbow offset. Keep global event tuning data-driven and independent of streamed floors. |
| `src/client/IndexModal.luau:8–10,22–43,64–107,114–174,177–202,208–242`; `src/client/init.client.luau:103–119,426–440`; `src/client/UITheme.luau:58–68` | Early layout uses one column per zone on desktop and stacks every set before controls on phones. Per-set text hardcodes 10%. Collection count is already based on catalog size. | Give the cup browser persistent controls and the city sets their own scrollable view. Choose columns from legible card width and available space. Show city name, completion and server bonus, derive mutation tabs from the catalog, and build 3D previews only for visible cards. Keep sparse snapshot normalization and search behavior. |
| `src/client/TutorialArrows.luau:12,172–220,312,379` | Literal `Zone1_MilkTea` guides floor/pad selection and prioritizes matching pickup attributes. While active the guide resolves targets as the player moves. | Use the catalog entry ID and handle streamed-in pads and active pickups with lifecycle signals. Keep nearest eligible pickup behavior and per-frame arrow positioning. |
| `src/client/CoinWallController.luau:12,79,100–102,158–160,188–205,229–265` | Per-wall visibility already uses indices. Prompt scans streamed zones and chooses the next available wall. | Use the exact next stage ID/index with a streamed wall registry. Show the rebirth requirement for the next gated wall and keep locked collision and server rejection even if a purchase prompt cannot be shown. |
| `src/server/PlayerStateService.luau:563–579`; `src/client/HeistUrgency.luau:38–51,353`; `src/client/init.client.luau:532–535`; `src/server/BaseService.luau:179–200,573,1156,1272`; `src/server/GearService.luau:178,283,305` | Safe Zone uses authored Z with a zero fallback. Some checks use the half-plane Z > boundary intentionally, including combat and gear restrictions. | Preserve the plaza boundary and consistent replication when the line is streamed out. Use floor extents for physical spawn/drop/trap placement and attack safety rather than reinterpreting the safe half-plane as the entire map. |
| `README.md:7`; `docs/ASSET_CONTRACT.md:13–15,23–24`; `docs/STYLE_BIBLE.md:8–13,23`; `docs/STUDIO_MCP_PROMPT_01.md:7,10–12` | Repo ownership summary and live docs describe the old map. Studio prompt describes the historical pilot sample. | Update the live contracts and summary at rollout. Keep the historical prompt as provenance, with the pilot review rule applied to new content. |

### Verification audit

| Current locations | Assumption or dependency | Implementation |
| --- | --- | --- |
| `tools/verify/catalog_check.luau:14–18,63–85,97–125,201–216` | Parallel zone/starter/rarity/scale/cost tables, exact zone and cup counts, position-based starters, exactly two cups per group. | Validate a dense array, round trips by ID and position, each set's nonempty membership and rarity/income ordering. Keep explicit fixtures for legacy IDs and the approved city order. Exercise variable group size. |
| `tools/verify/catalog_check.luau:292–323,457–529,532–536,600–602,633` | Cafe timetables embed #59 income estimates; speed frontier uses five Normal income samples, old speed-step ranges and a post-Zone-5 step. Trap fixtures have five prices. | Use city-sim benchmark inputs/output and assert actual gates and target windows separately. Keep lookup/income validation and exercise first/last trap prices. Test the final speed build against the actual ladder. |
| `tools/verify/gameplay_check.luau:488–519,521–535,874–885,928–1034,1038–1057,1069–1090,1102–1132` | Short fallback fixture, four hardcoded stepped gates and boards; old purchase prices, out-of-range index 6, old inferred tiers and cases intentionally skipping missing gates. | Build fixture gates from geometry and price rows, use count + 1 for bad requests, keep targeted rotated/offset wall cases and replace skip behavior with missing-gate rejection. Separate schema-version and legacy inference fixtures. |
| `tools/verify/gameplay_check.luau:1388–1398,1428–1476,1482–1488,1526–1530,1732–1733,1839–1840,1979,2058` | Counts ten pickups and five guards, hardcoded nest/chase/recommended arrays, final-stage escape at index 5, Z=880, wall list and old dash/throw spans. Refill assumes two pads in each of five folders. | Derive totals from authored pads and population policy. Parameterize geometry and tier capability, keep value-level tuning checks in the sim and exercise a run at the actual final edge. |
| `tools/verify/gameplay_check.luau:2428–2430,2503–2518,2536–2630,2873–2895,3050–3115,3280–3290,3701–3740,3812–3816,3877–3879,4048–4107` | Neighbor-guard tests intentionally use two early stages. Stage 3 stands for Legendary, stage 5 for Secret and the final trap case. First-five home fixtures and three rig cases deliberately assign different shapes. | Keep small explicit origin and rig fixtures, select rarity cases by cup ID and its live zone, derive final ID and trigger totals from the catalog. |
| `tools/verify/gameplay_check.luau:5644–5673,5938–5947,6154,6443–6447,7007–7017,7065,7441–7466,7755,8153,8227–8239,8328–8463` | Fixtures use fixed unlock levels, old trap quotes and selected origins for weather, holds and PvP. Some assume particular cup/rarity pairs in those origins. | Keep intentional adjacent-stage fixtures, derive prices and required unlock from the selected fixture, and select effect/rarity cups by purpose. Cover a far-stage spawn, hold, drop/regrab and weather roll. The offline duration literal here belongs to the offline economy. |
| `tools/verify/gameplay_check.luau:8538–8551,8589,8626–8629,8769–8771,8812–8845,8921,8946,8962–8964,8992,9418,9581,9982–9998` | Index tests complete pairs on sequential pedestal slots, hardcode old set bonus and IDs, and assume every cup fits in the ground slots. Save checks use old frontiers and derived fields. | Seed full discoveries independently of available seats, test deposits on a small subset, recompute current sets and validate the legacy floor, offline cash, storage and Rebirth retention against shared rules. |
| `tools/verify/gameplay_check.luau:10146–10193,10214–10228,10270–10276,10309–10325,10331–10368,10413–10429` | #59's geometry constants, two-cups-on-wall assumption, five-set income formula, old early-speed reach, exact old coordinates and time/retention assertions. | Port the method to catalog fixtures and use the city sim's tabulated wall, escape and tier evidence. Keep a deliberate T0 early-stage assertion and compare the old and proposed time/retention envelopes. |
| `tools/verify/gameplay_check.luau:10443–10451,10559,10604–10623,10663,10778–10790,10938,10966,11086–11100,11150–11151` | Attack unit and integration fixtures use old index enablement, Z=880, a single wall coordinate, a hardcoded far endpoint and selected stage 3/4/5 guards. | Generate bounds and all walls from layout. Select guards by capability for multi-zone throw spend and dash tests, and explicit first/last eligible stages for boundary tests. |
| `tools/verify/ui_check.luau:338,1588–1622,1660–1677,1804–1830,1856–1909,2051–2054,8415–8455,9112,9388–9392` | Tutorial literals and source mutations expect the old ID expression. Index snapshots exercise an old final ID, hardcode the full bonus, depend on panel layout/title, and test original completion copy. | Keep named legacy payload fixtures as compatibility tests. Exercise ordered city cards, all catalog sets, new bonus copy, both phone orientations, scrolling to the last cup and small text readability. Use behavior checks or update mutation targets for the new code. |
| `tools/verify/ui_check.luau:211–212,2637–2644,4519–4692,6728–6736,9924–9970` | Trap display uses five fixed strings. Wall fixtures model streamed early walls. Rainbow fixture already looks up the final catalog entry. | Derive captions from current prices and assert upper-stage prices and tier-gated prompts. Test a missing next wall, metadata with final floor streamed out, late streams and one valid remote payload. |

## 2. Cup lineup and save migration

Both starter stages get a second cup. The existing cups retain their IDs, assets, rarity and base income. Cup availability moves with the signature drink. For every **New** row below, Claude authors exactly one `Model` at `ReplicatedStorage.Assets.Bobas.<assetName>` with the listed `BobaId` attribute, a `PrimaryPart`, a bottom-center pivot, and the existing `CarryOffset` convention. Use readable toppings and silhouettes to distinguish each pair. Reuse the current rarity auras, mutations and weather effect templates. The names below are Studio model names. Use approved art assets or the ordinary named fallback during development.

### Cup roster
| Stage | bobaId / assetName | Status | Rarity | Hold (s) | Base $/s |
| ---: | --- | --- | --- | ---: | ---: |
| 1 | `classic_milk_tea` | Existing | Common | 0.00 | 5 |
| 1 | `vanilla_milk_tea` | New | Common | 0.00 | 11 |
| 2 | `honey_pearl_tea` | Existing | Rare | 0.00 | 12 |
| 2 | `honey_jasmine_boba` | New | Rare | 0.00 | 15 |
| 3 | `matcha_latte` | Existing | Epic | 0.50 | 28 |
| 3 | `matcha_cream_boba` | Existing | Epic | 0.50 | 34 |
| 4 | `vietnamese_coffee_boba` | New | Epic | 0.50 | 45 |
| 4 | `condensed_milk_coffee_boba` | New | Epic | 0.50 | 54 |
| 5 | `taro_pearl` | Existing | Legendary | 0.75 | 65 |
| 5 | `ube_cloud_boba` | Existing | Legendary | 0.75 | 78 |
| 6 | `brown_sugar_tiger` | Existing | Mythic | 1.00 | 145 |
| 6 | `caramel_pearls` | Existing | Mythic | 1.00 | 165 |
| 7 | `cheese_foam_boba` | New | Mythic | 1.00 | 180 |
| 7 | `roasted_oolong_cheese_foam` | New | Mythic | 1.00 | 200 |
| 8 | `mango_pomelo_boba` | New | Mythic | 1.00 | 210 |
| 8 | `coconut_mango_pomelo` | New | Mythic | 1.00 | 230 |
| 9 | `strawberry_matcha_boba` | New | Secret | 1.50 | 240 |
| 9 | `strawberry_matcha_cream` | New | Secret | 1.50 | 255 |
| 10 | `lychee_oolong_boba` | New | Secret | 1.50 | 265 |
| 10 | `lychee_oolong_jelly` | New | Secret | 1.50 | 280 |
| 11 | `sunset_black_sesame` | New | Secret | 1.50 | 290 |
| 11 | `black_sesame_cream` | New | Secret | 1.50 | 310 |
| 12 | `midnight_galaxy` | Existing | Secret | 1.50 | 320 |
| 12 | `stardust_boba` | Existing | Secret | 1.50 | 375 |

### Migration on first city-format load

- Keep DataStore `StealABoba_v1` and `player_<UserId>`. Introduce save format `version = 2`. Run a pure v1-to-v2 transform on the record used by the existing successful lock acquisition, before current normalization and offline credit. Treat missing version as legacy. Re-execution of the `UpdateAsync` transform produces the same result from the same input. Persist the upgraded record with the lock and the existing one-time offline-credit transaction. A future unknown version should stop that session from writing. Retire v1 server builds before enabling v2 writes. Any rollback build must retain v2 read/write support.
- Preserve an explicit valid v1 numeric frontier by position, including the free entry. A v1 player at old zone 2, 3, 4 or 5 starts at city stage 2, 3, 4 or 5 respectively. Those walls stay paid. They must earn later walls normally. An explicit invalid legacy number defaults to the entry. If the legacy field is missing, infer the largest **old** index across valid placed cups, stored cups and discoveries using the frozen v1 map below, defaulting to the entry. Current-format missing or invalid frontier defaults to the entry and valid current positions are preserved. Do the legacy inference before looking up a moved cup in the city catalog. A paid stage remains usable at its saved position even if its theme changes. Reacquiring a rehomed drink on the runway follows its new stage, while existing trophies, pedestal income, storage, sell, shake, rebirth keep choices and Index cards remain usable immediately.

| Legacy position | Frozen v1 membership for frontier inference and earned-set calculation |
| ---: | --- |
| 1 | `classic_milk_tea`, `honey_pearl_tea` |
| 2 | `matcha_latte`, `matcha_cream_boba` |
| 3 | `taro_pearl`, `ube_cloud_boba` |
| 4 | `brown_sugar_tiger`, `caramel_pearls` |
| 5 | `midnight_galaxy`, `stardust_boba` |

- Keep every valid `bobaId:mutation` discovery exactly. Keep cup IDs, asset names, UIDs, XP, effect, mutation and slot. A previously discovered Midnight Galaxy still appears in the Index before the player can physically reach Koreatown LA. Do the same for previously owned cups that are above the player's current frontier. Owning a cup is distinct from accessing the stage where it spawns.
- `completedIndexSets` is a snapshot field derived by `getIndexSets`; it has never been a durable award list. Calculate a frozen `legacyCompletedSetCount` from the v1 pairs and v1 discoveries at migration, using any valid mutation per member, then save it once. On every current evaluation, complete a current set only if every cup in its nonempty lineup has been discovered. Return the current zone IDs in catalog order. Riverside may become incomplete if the legacy pair was finished and Vanilla Milk Tea is missing. Previously discovered Matcha, Taro, Brown Sugar or Midnight Galaxy pairs immediately complete their current sets. A new variant of the same cup contributes no extra set progress. Modern sets and discoveries survive Rebirth.
- Pay the greater of the earned legacy rate (`legacyCompletedSetCount × old 10%`) and the current city rate. A veteran retains their earned income without a permanent additive advantage or false completion marks. The snapshot total reports the effective rate. When the floor applies, show a brief earned legacy bonus label if the snapshot supplies that detail. Never turn old set IDs into new set-completion flags. Cover both an incomplete legacy set and a fully completed v1 Index with no new discoveries, plus v2 reload, offline credit, Rebirth and unearned late-stage rejection. The frozen v1 map and rate live only in the migration logic and its fixtures.

## 3. Economy and pacing

The tables below are verbatim from `lune run tools/city_stages_sim.luau`. The proposal lives in that standalone sim. It loads the repository's catalogs and level curve. The economy comparison extends `catalog_check.luau:457–529`; the run policy and geometry extend `gameplay_check.luau:10126–10430`.

- **Wall minutes** divide the wall price by six previous-stage Normal level-one cups at the unweighted lineup average, then convert seconds to minutes. This isolates the wall price at a common cafe size. The speed step uses the cheapest incremental path from the preceding frontier, retaining equal-cost builds and respecting each tier's purchases. **Wall + step minutes** use the same reference and therefore exclude previous spending, rebirth resets, Index bonus and travel time. The eligible-tier column includes only that tier’s cash multiplier. Recommendations are about escape and guide the sim's buying policy. They are advisory in live progression. Only a listed wall tier is a new enforced rebirth requirement.
- The trip model uses the average of the two near-pad diagonals from X=0. Nests alternate X=±32 and use `(stageIndex − 0.5) × 176` for Z. Near pads are at nest Z minus 12.96; paid wall fronts use `(stageIndex − 1) × 176 + 10`. The wall purchase happens on the outbound crossing with no extra detour. The cafe approach is unencumbered both ways; the return runway leg uses carry speed. Each trip deposits or replaces the lowest-earning cup and collects passive cash. The model uses live normal spawn weights from the #59 methodology, weighted cup and mutation income, the live XP multiplier, real sequential speed prices, shoe gates and preserved shoes, the retained three cups with XP, and the original spending rule to save once a rebirth is roughly a minute away.
- The solo run has clear weather, no effects, no PvP, no failed steals, and assumes each city set is discovered on wall arrival as in #59. Read its minutes as policy-specific estimates. The optional cafe run buys seats, a second floor and affordable decorations using the same cheapest-upgrade policy, with real CafeCatalog prices and bonus limits. Upgrades compete with cash reserved for Rebirth. T7 has no next Rebirth and instead measures the first final-stage return after the T7 reset. Production uses actual discoveries, carried cups and catalog effects.
- Use `IndexIncomeBonusPerSet = 0.05` with the maximum derived from the count of nonempty catalog sets times the same rate. For the proposed roster that is +60%. Apply the migration floor before the normal additive Index and decoration bracket in `computeIncome`. The sim's $100/s example below shows the resulting change. Keep decoration capping within the existing economy rule.

### Stage economy
| Stage | City | Drink | zoneId | Wall Z | Wall $ | Chase | Recommended | Scale | Trap $ | Bases $/s | Prev. $/s | Wall min |
| ---: | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: |
| 1 | Riverside | Classic Milk Tea | `Zone1_MilkTea` | — | 0 | 10.62 | 16.00 | 1.20 | 250 | 5 / 11 | — | — |
| 2 | Diamond Bar | Honey Pearl | `Zone2_Matcha` | 186 | 3000 | 12.20 | 18.00 | 1.24 | 1000 | 12 / 15 | 48 | 1.04 |
| 3 | Rowland Heights | Matcha | `Zone3_Taro` | 362 | 7000 | 15.40 | 23.00 | 1.28 | 2500 | 28 / 34 | 81 | 1.44 |
| 4 | Garden Grove | Vietnamese Coffee Boba | `Zone4_BrownSugar` | 538 | 15000 | 17.00 | 26.00 | 1.32 | 5000 | 45 / 54 | 186 | 1.34 |
| 5 | Irvine | Taro | `Zone5_MidnightGalaxy` | 714 | 18000 | 20.30 | 30.90 | 1.36 | 10000 | 65 / 78 | 297 | 1.01 |
| 6 | Arcadia | Brown Sugar | `Zone6_BrownSugar` | 890 | 35000 | 20.80 | 33.50 | 1.40 | 15000 | 145 / 165 | 429 | 1.36 |
| 7 | San Gabriel (626) | Cheese Foam | `Zone7_CheeseFoam` | 1066 | 60000 | 24.60 | 39.60 | 1.44 | 22000 | 180 / 200 | 930 | 1.08 |
| 8 | Milpitas | Mango Pomelo | `Zone8_MangoPomelo` | 1242 | 95000 | 27.00 | 43.50 | 1.48 | 30000 | 210 / 230 | 1140 | 1.39 |
| 9 | San Jose | Strawberry Matcha | `Zone9_StrawberryMatcha` | 1418 | 120000 | 28.50 | 48.00 | 1.52 | 40000 | 240 / 255 | 1320 | 1.52 |
| 10 | Alhambra | Lychee Oolong | `Zone10_LycheeOolong` | 1594 | 140000 | 32.00 | 54.00 | 1.56 | 52000 | 265 / 280 | 1485 | 1.57 |
| 11 | San Francisco | Sunset Black Sesame | `Zone11_SunsetBlackSesame` | 1770 | 165000 | 35.00 | 60.00 | 1.60 | 66000 | 290 / 310 | 1635 | 1.68 |
| 12 | Koreatown LA | Midnight Galaxy | `Zone12_MidnightGalaxy` | 1946 | 185000 | 36.00 | 61.10 | 1.64 | 82000 | 320 / 375 | 1800 | 1.71 |

### Speed steps and escape
| Stage | Earliest speed tier | Wall gate | Earliest eligible | Example build | Speed step $ | Wall + step min | With eligible tier multiplier | At recommendation typical / slowest margin (studs) | At build slowest margin (studs) | Slowest near-pad closest gap (studs) |
| ---: | --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | T0 | T0 | T0 | Lv 1 None (16.00) | 0 | — | — | 18.1 / 13.7 | 13.7 | 18.3 |
| 2 | T0 | T0 | T0 | Lv 2 None (18.00) | 400 | 1.18 | 1.18 | 34.7 / 19.7 | 19.7 | 18.3 |
| 3 | T0 | T0 | T0 | Lv 4 None (23.00) | 2700 | 2.00 | 2.00 | 46.0 / 18.8 | 18.8 | 18.3 |
| 4 | T0 | T0 | T0 | Lv 5 None (26.00) | 3500 | 1.66 | 1.66 | 75.9 / 38.4 | 38.4 | 18.3 |
| 5 | T0 | T0 | T0 | Lv 5 RunningShoes (31.20) | 15000 | 1.85 | 1.85 | 64.6 / 11.7 | 19.2 | 18.3 |
| 6 | T0 | T0 | T0 | Lv 7 RunningShoes (33.60) | 15000 | 1.94 | 1.94 | 89.1 / 22.1 | 24.9 | 18.3 |
| 7 | T1 | T0 | T1 | Lv 7 GalaxyKicks (39.76) | 60000 | 2.15 | 1.43 | 105.0 / 25.6 | 30.1 | 18.3 |
| 8 | T1 | T0 | T1 | Lv 10 GalaxyKicks (44.02) | 55000 | 2.19 | 1.46 | 121.7 / 30.1 | 45.3 | 18.3 |
| 9 | T2 | T0 | T2 | Lv 10 CometKicks (48.05) | 120000 | 3.03 | 1.52 | 136.1 / 26.9 | 28.4 | 18.3 |
| 10 | T3 | T0 | T3 | Lv 14 CometKicks (54.25) | 297000 | 4.90 | 1.63 | 155.2 / 33.3 | 40.8 | 18.3 |
| 11 | T4 | T0 | T4 | Lv 15 BobaBlitz (61.20) | 800000 | 9.84 | 2.19 | 197.8 / 65.0 | 100.0 | 18.3 |
| 12 | T4 | T5 | T5 | Lv 15 BobaBlitz (61.20) | 0 | 1.71 | 0.26 | 197.6 / 50.6 | 53.8 | 18.3 |

### Live speed and shoe gates
| Tier | Newly offered Speed levels (speed; price) | Newly offered shoes (multiplier; price) |
| --- | --- | --- |
| T0 | Lv 1 (16; $0), Lv 2 (18; $400), Lv 3 (20; $900), Lv 4 (23; $1800), Lv 5 (26; $3500), Lv 6 (27; $6000), Lv 7 (28; $9000), Lv 8 (29; $13000) | Sneakers (1.10x; $1500), RunningShoes (1.20x; $15000), RocketBoots (1.30x; $30000) |
| T1 | Lv 9 (30; $18000), Lv 10 (31; $24000) | GalaxyKicks (1.42x; $60000) |
| T2 | Lv 11 (32; $32000), Lv 12 (33; $45000) | CometKicks (1.55x; $120000) |
| T3 | Lv 13 (34; $70000), Lv 14 (35; $150000) | BobaBlitz (1.70x; $500000) |
| T4 | Lv 15 (36; $300000) | — |
| T5 | — | — |
| T6 | — | — |
| T7 | — | — |

### Rebirth pacing
| Tier | Next | Next cash | Min | Max speed | Speed-only / gate-eligible stage | Highest run | Before $/s | Kept | Next first min $/s | Seats | Decorations |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| T0 | T1 | 75000 | 18.56 | 37.70 | 6 / 6 | 5 | 538.37 | 3 | 468.88 | 7 | 0 |
| T1 | T2 | 1200000 | 15.11 | 44.02 | 8 / 8 | 8 | 4949.13 | 3 | 2347.13 | 10 | 0 |
| T2 | T3 | 6750000 | 17.84 | 51.15 | 9 / 9 | 9 | 9498.19 | 3 | 4443.76 | 10 | 0 |
| T3 | T4 | 15500000 | 21.63 | 59.50 | 10 / 10 | 10 | 17228.53 | 3 | 7992.27 | 10 | 0 |
| T4 | T5 | 27500000 | 21.59 | 61.20 | 12 / 11 | 11 | 29286.16 | 3 | 13074.85 | 10 | 0 |
| T5 | T6 | 47000000 | 23.39 | 61.20 | 12 / 12 | 12 | 49742.88 | 3 | 22858.81 | 10 | 0 |
| T6 | T7 | 80000000 | 23.51 | 61.20 | 12 / 12 | 12 | 78373.05 | 3 | 38155.30 | 10 | 0 |
| T7 | Stage 12 run | — | 2.50 | 61.20 | 12 / 12 | 12 | 48414.62 | — | — | 10 | 0 |

First stage 12 run at T5.

### Rebirth pacing with cafe upgrades
| Tier | Next | Next cash | Min | Max speed | Speed-only / gate-eligible stage | Highest run | Before $/s | Kept | Next first min $/s | Seats | Decorations |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| T0 | T1 | 75000 | 18.56 | 37.70 | 6 / 6 | 5 | 538.37 | 3 | 468.88 | 7 | 0 |
| T1 | T2 | 1200000 | 16.45 | 44.02 | 8 / 8 | 8 | 5493.00 | 3 | 2451.60 | 10 | 1 |
| T2 | T3 | 6750000 | 20.52 | 51.15 | 9 / 9 | 9 | 10178.23 | 3 | 4740.24 | 10 | 2 |
| T3 | T4 | 15500000 | 33.21 | 59.50 | 10 / 10 | 10 | 32932.53 | 3 | 9168.46 | 20 | 3 |
| T4 | T5 | 27500000 | 24.35 | 61.20 | 12 / 11 | 11 | 63289.21 | 3 | 15593.83 | 20 | 4 |
| T5 | T6 | 47000000 | 25.01 | 61.20 | 12 / 12 | 12 | 108698.22 | 3 | 26969.89 | 20 | 5 |
| T6 | T7 | 80000000 | 26.51 | 61.20 | 12 / 12 | 12 | 178664.60 | 3 | 47268.74 | 20 | 6 |
| T7 | Stage 12 run | — | 2.50 | 61.20 | 12 / 12 | 12 | 59229.41 | — | — | 20 | 6 |

First stage 12 run at T5.

### Interpretation

- Wall purchase times are within the 1–2 minute reference window. Speed-step costs push the raw combined reference above it at stages 7–11, with the largest step at stage 11 when the player needs Speed 15 and Boba Blitz on the example path. Applying the eligible tier multiplier brings stages 7–10 back into the target window. Stage 11 still takes 2.19 minutes at that reference and stage 12 is 0.26 minutes after T5 eligibility. Real runs also retain shoes and can benefit from Index and other bonuses.
- Keep all Speed levels, shoes, rebirth cash thresholds and existing purchase gates. Add a `requiredRebirth = 5` field on the final wall with the same shared gate rule on every row. The unmodified ladder already reaches the final speed at T4. With the wall gate both spend policies first finish stage 12 at T5. Put the city unlock in the Rebirth preview and on the locked wall, including the cash requirement. Both purchasing and the physical/grab boundary must enforce the tier.
- The old #59 early-rebirth check targeted 5–15 minutes for T0–T2 and a first-minute retained income of at least 40%. The city base case takes 18.56, 15.11 and 17.84 minutes for those tiers. Moving Honey out of the entry stage and adding useful walls, runway travel and upgrades before the first rebirth changes that curve. With cafe purchases it also takes 33.21 minutes to go from T3 to T4, and rebirthing with an upper floor drops first-minute retained income below the old 40% threshold. The new proposal should retain the planned cash thresholds pending a live pacing test. If the old early target is mandatory, retune early income and spending points using the full run model before accepting the catalog. Leave the late speed ladder out of that early fix.
- Read the three escape columns as clear-run evidence. The analytical route compares the guard's post-wake reach with typical and slowest-mutation carrier travel. The two-dimensional verifier applies the actual near-pad offset and bonk radius to a straight return; either near pad gives the same result on its mirrored constant-X route. Far pads, steering, remote latency, special attack timing and weather require Studio runs before accepting the difficulty tuning.

## 4. Difficulty and scale budget

### Difficulty policy

- Give every stage one guard. Use a shared capability rule derived from its highest natural spawn rarity by catalog order. Baseline pursuit applies to all, dash unlocks at Legendary, throw at Mythic. On this roster that introduces them at Irvine and Arcadia respectively, giving the new short early ladder time to teach carrying. The rule preserves the old capability introductions when applied to the original rarity progression. There is no ceiling on stage index. Use the same resolved capabilities for the guard, attack tests and displayed hints.
- Use each row's chase speed, return at chase speed divided by the existing return ratio, and use one shared 0.4 s wake delay from sleep. Retain wake cues during a grab hold, instant re-aggro while returning, nearest valid origin carrier, and cancellation at the Safe Zone. Preserve origin ID, pickup identity, wall entitlement and return-pad behavior through a drop, claim or handoff. Derive floor fallback for an unknown origin from the actual stage interval. Keep authoritative movement, bonk and carry validation on the server.
- Keep the existing dash windup, locked direction, lateral dodge, stumble, attack spacing and per-chase rules. Keep throws telegraphed at a fixed landing point, per carry, with existing slow and cancel semantics. Use actual aggregate runway bounds and each wall interval for throw landing checks and test dash edge exits. Validate enough lateral room around pads and throughout the runway for the existing dash dodge and throw escape. Do not count throw-hit recovery as ordinary clear-run escape. Apply trap, stun and fog according to their existing state and timing rules.
- Use EventCatalog for all weather rates, carry/income modifiers and fog pursuit behavior. Weather is global and eligible spawns and carriers participate by the usual rules across all cities. Use the stable far-edge metadata for rainbow placement. Each city can use assets in its own palette within the locked Lighting preset. Verify the runway at clear weather, Foggy Morning, Windy Day, rush/storm, and event start/end with late stages streamed in and out.

### Calculated budget

Runway: 12 stages × 176 studs = 2112 studs; first / final nest Z 88.00 / 2024.00; near pads 12.96 studs toward Z 0.

Plaza 60 studs each way; turnaround 3 s; wake 0.4 s. Index +5% per set; cap +60%. Benchmark 6 seats.

Frame 16.67 ms at 60 Hz; decision step 0.2 s (5 Hz). Guards/frame 5 → 12; guard visits/s 300 → 720; decision visits/s 25 → 60.

At 6 carriers: 72 target comparisons/step, 360/s; 48 pads, up to 36 pad cups; station visits 48 per full fill sweep.

Index: 24 cups (14 new); 50 → 120 discovery keys; JSON discovery object 1466 → 3916 bytes (+2450).

Pose upper bound: 4320 joint visits/s; a 12-float32 transform payload would be 207.4 kB/s/client before encoding or overhead.

At 6 dirty players and 60 s autosaves: 6 writes/min and 14.7 kB/min added logical discovery JSON.

For $100/s before Index and decoration bonuses: $105/s after one city set, $160/s at full city Index, $210/s at full Index plus capped decorations.

Representative full profile JSON with 20 placed cups, 30 stored cups and all discoveries: 6836 B legacy → 9315 B city.

### Structural changes and measurement gate

The sim counts work and encodes the discovery and full-profile fixtures as JSON. The full-profile comparison fills every seat and storage slot with identical legacy cup records in both formats to isolate discovery and migration growth. Runtime costs for Roblox physics, Luau on mobile, packet encoding and Studio art require measurement. The current server-side posing and repeated global scans need a structural change before claiming 60 fps at city scale.

| Path and source | What grows | Change and evidence for the implementation PR |
| --- | --- | --- |
| AI frame work and replication, `src/server/BaristaAIService.luau:298–369,458–462,850–877,925–946,1061` | A quiet full map still visits sleeping rigs. Per-joint ancestry checks and changing `Motor6D.C0` can create Lua work and replicated property churn. The raw transform estimate above is an illustration per fully interested client. Actual engine encoding, coalescing and streaming determine wire bytes. | Move decorative sleep/wake/stride pose to client-local `Motor6D.Transform` or an approved Animator track from replicated phase/state transitions, with local binding on stream in and cleanup on stream out. Keep physical root, hit decisions and attack warnings authoritative. Drive server frame work from active movements and pending attacks, make rest and deadlines state transitions, and profile task scheduling. Compare total script and physics CPU and per-client data/physics receive with quiet, spread-out and simultaneous chase cases. |
| Decision step and trap lookup, `src/server/BaristaAIService.luau:834–846,883–941`; `src/server/GearService.luau:211–240` | The step builds a carrier list, then each guard scans rivals. `consumeTrapAt` scans the trap registry for each check and can also be called during attack frames. | Group live carriers once by origin; let each guard test only its candidates and choose nearest. Keep direct player-to-carrier lookup for attack continuity. Route unknown origins by Z into a stage interval. For traps with measured scan cost, use world-space intersection buckets and check neighboring cells across boundaries. Report comparisons/step, allocation/GC, and p50/p95/p99 time both on ordinary frames and on decision frames. |
| Pickup refill/return and hold/reveal, `src/server/RunwayService.luau:526–545,738–796,1370–1411,1426–1478,1751–1827` | A full refill traverses every stage and repeatedly scans global pickup data. Repeating this at six-second cadence and with per-hold scans makes cost grow faster than floor size. | Update pickup ownership, per-pad occupants, per-stage population and active holds synchronously at create/claim/drop/remove. Refill from the affected stages and fill eligibility events under the existing cadence. Keep weather work proportional to eligible pickups. Test concurrent claim, failed asset clone, reparent, bonk and return for duplicate or lost pickups. Report inspections and Lua allocation per refill, reveal and return, including rush transition. |
| Map/cup replication, `default.project.json:4–33`; `src/client/WeatherController.luau:113–133`; `src/client/CoinWallController.luau:188–265` | Streamed scenery and runtime rigs extend over 2,112 studs. Cup and guard templates under ReplicatedStorage can contribute to join size independently of streaming. Long sightlines, textures, Instance count and physics dominate independently of Lua loop counts. | Confirm streaming configuration in Studio. Use independently streamable stage chunks, uncomplicated collision geometry and measured materials/mesh reuse, with authoritative map endpoints outside the streamed stage interior. Validate per-player wall collision on stream-in before interaction. Capture initial and travel-time Instance/texture memory, draw calls, triangles, physics step, client CPU/GPU frame and data send/receive. Use actual rig/model assets in the worst visibility case as well as the split-player case. |
| Save volume and StateSync, `src/server/DataService.luau:18–39,77–86,199–233,357–367,496–502,764–819`; `src/server/PlayerStateService.luau:413–474` | Discovery keys grow; slot and storage counts are separate existing systems. The serialized discovery object adds about 2.45 kB at full completion. The autosave rate in the sim is steady state for the six-cafe scenario. Join, final saves and session lock refresh add requests independently. Runtime StateSync can send discovery state more often than a save. | Use actual serialized full profile bytes and `UpdateAsync` request counts and rates under dirty autosaves, clean refresh and join/leave/shutdown burst. Record request budget and churn per player. For StateSync, publish collections when they change if profiles show repeated identical payloads dominating. Keep write ownership and exact persisted discoveries. No new backend quotas or truncation are needed for this size increase. |

Treat the 16.67 ms frame as the deadline on a representative low-end phone and on the server, with CPU and GPU measured separately. Measure the shipped scene first. On decision frames, the available Lua time is the deadline minus measured engine, physics, replication and other scripts on those same frames. The decision job must fit that residual in the frame it runs. Using its average over the 0.2 s interval would hide spikes. Record frame counts above the deadline as well as the percentiles, with profiler labels for frame AI, step AI, refill, StateSync and each client controller. For bandwidth, compare measured per-client outbound and receive peaks with observed delivery capacity on the test connection, and record whether latency or queues grow during a full-relevance chase and a join. Compare both total server send and affected client receive. Publish the hardware, active players, visible assets, measured bytes/second and before/after frame and step timings in the PR. Keep changes with measured gains. Existing gameplay spawn populations, attack rules and DataStore schedules remain budget inputs.

## 5. Implementation PRs in merge order

These are future change allowlists. Ship the combined code and authored assets together after staging verification and save-cutover checks.

| Order and owner | Exact repository file allowlist | Dependency and acceptance |
| --- | --- | --- |
| 1 · Engineer A · Pure contracts | `src/shared/RunwayGeometry.luau` (new), `src/shared/BaristaPose.luau` (new), `src/server/CityStageMigration.luau` (new), `tools/verify/city_stage_contract_check.luau` (new) | Standalone geometry, cosmetic motion calculation and reversible test fixtures for the pure save transform. No live activation. Verify dense order, wall positions, immutable legacy membership and repeatability. |
| 2 · Engineer B · Client | `src/client/IndexModal.luau`, `src/client/WeatherController.luau`, `src/client/CoinWallController.luau`, `src/client/TutorialArrows.luau`, `src/client/RebirthModal.luau`, `src/client/UITheme.luau`, `src/client/init.client.luau`, `src/client/BaristaPoseController.luau` (new), `tools/verify/ui_check.luau` | Depends on 1. Make layout and labels adaptive on the current catalog and exercise expanded fixtures. Read the existing display name and optional new metadata, tolerate rollout of current payloads, and bind local pose when the server publishes a pose state. Verify streamed walls, safe boundary, late-stage rebirth copy, search, previews and phone layouts. |
| 3 · Engineer A · Runway runtime | `src/server/RunwayService.luau`, `src/server/BaristaAIService.luau`, `src/server/BaristaDash.luau`, `src/server/BaristaThrow.luau`, `src/server/GearService.luau`, `src/server/Bootstrap.server.luau`, `tools/verify/gameplay_check.luau` | Depends on 1–2. Land the stage-aware spawn and guard scheduling, pose state, attack capabilities and map geometry integration on the current lineup. Preserve the old capability introductions under the original rarities. Generalize existing gameplay fixtures for both catalog shapes. Use a 12-stage fixture for the architecture benchmark before activating the lineup. |
| 4 · Engineer A · Catalog and save activation | `src/shared/BobaCatalog.luau`, `src/shared/GearCatalog.luau`, `src/server/AssetFallback.luau`, `src/server/PlayerStateService.luau`, `src/server/DataService.luau`, `src/server/CoinWallService.luau`, `tools/verify/catalog_check.luau`, `tools/verify/city_stage_save_check.luau` (new) | Depends on 3. Land the roster, stage attributes, floor and wall fallbacks, T5 authority and migration as one activation. Keep existing save and gate compatibility fixtures, add v2 session-lock/rollback-policy and buy/rejoin/Rebirth tests in the city save verifier. Reproduce the city sim tables and verify the standalone Rojo build. |
| 5 · Claude · Studio integration | No repository files. Studio instances under `Workspace.Map.Runway.<zoneId>` and `ReplicatedStorage.Assets.Baristas.<zoneId>` are exactly the IDs in the stage table. `ReplicatedStorage.Assets.Bobas.<assetName>` is limited to the New rows in the cup table. Studio streaming configuration for the rollout place. | Riverside and San Gabriel pilots can proceed now against the approved contract. After pilot QC, stage the remaining modules in Team Create. Validate placements, collision and template attributes against build 4. Promote after both code and art pass the gameplay and measurement gates. |
| 6 · Engineer A · Contract documentation | `docs/ASSET_CONTRACT.md`, `docs/STYLE_BIBLE.md`, `README.md` | Depends on 4–5. Replace the active five-zone descriptions with the approved final contract. Link the Studio checklist and deployed measurements in the PR. Update the vault through its normal post-merge workflow. |

### Open Questions / Decisions for Lead

- Approve the T5 final-wall requirement and the earned legacy Index floor. The requirement gives T5 an access milestone with the existing ladder. The floor preserves veteran earnings and can postpone visible bonus increases until enough city sets are completed.
- Decide whether the historical early-rebirth window remains a release requirement. The wall target and T5 landing pass the standalone checks, while the modeled early rebirths take longer. Review observed early-session pace and the upper-floor rebirth drop before freezing the economy.
