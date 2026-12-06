#!/usr/bin/env python3
"""Enforce Stripper global filter freshness and custom-map add: safety rules."""

from __future__ import annotations

import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
EXPAND_SCRIPT = REPO_ROOT / "scripts" / "stripper" / "expand_global_filters.py"
MAPS_DIR = REPO_ROOT / "cfg" / "stripper" / "zonemod_anne" / "maps"
NAV_FIXES_DIR = REPO_ROOT / "scripts" / "vscripts" / "nav_fixes"
ANNE_NAV_DIR = REPO_ROOT / "maps" / "anne_nav"

OFFICIAL_MAP_RE = re.compile(r"^c([1-9]|1[0-4])m\d+_", re.IGNORECASE)
BEGIN_PREFIX = "; BEGIN GENERATED GLOBAL FILTERS: "
END_MARKER = "; END GENERATED GLOBAL FILTERS"

FORBIDDEN_UNCONDITIONAL_CLASSES = {
    "func_simpleladder",
    "func_ladder",
    "func_nav_blocker",
    "script_nav_blocker",
    "func_playerinfected_clip",
    "func_playerghostinfected_clip",
    "func_clip_vphysics",
    "point_nav_attribute_region",
}
PLAYER_BLOCKER_CLASSES = {"env_physics_blocker", "env_player_blocker"}
PROP_CLASSES = {
    "prop_dynamic",
    "prop_dynamic_override",
    "prop_physics",
    "prop_physics_override",
    "prop_physics_multiplayer",
}

# Frozen legacy allowlist for pre-existing custom-map add: geometry/props in HEAD
# that lack a matching nav_fixes script. Counts may decrease (cleanup), never increase.
GRANDFATHERED_CUSTOM_MAP_BLOCKS: dict[str, dict[str, int]] = {
    "AirCrash.cfg": {
        "prop_physics|solid=6|model=models/props_vehicles/pickup_truck_2004.mdl|origin=-1297 6765 108": 1,
        "prop_physics|solid=6|model=models/props_foliage/tree_trunk_fallen.mdl|origin=-3608 4994 176": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/tractor.mdl|origin=-4419 7176 131": 1,
        "prop_dynamic|solid=6|model=models/props_unique/haybails_single.mdl|origin=4418 -846 150": 1,
    },
    "CityHall.cfg": {
        "prop_dynamic|solid=6|model=models/props/de_prodigy/concretebags2.mdl|origin=4874 6057 -112": 1,
    },
    "OutSkirts.cfg": {
        "prop_dynamic|solid=6|model=models/props_urban/fence002_128.mdl|origin=-5367 -1192 -177": 1,
    },
    "RiverMotel.cfg": {
        "prop_dynamic|solid=6|model=models/props_swamp/plank001b_192.mdl|origin=-6253 4095 -204": 1,
    },
    "cdta_01detour.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/police_car_glass.mdl|origin=5817.21 -1340.7 262": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan_glass.mdl|origin=659.964 -2339.14 603": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan_glass.mdl|origin=-2422 -3069 146.412": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan_glass.mdl|origin=-693.451 -2417.72 128.397": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/police_car_glass.mdl|origin=-373 -2086.96 131.273": 1,
        "env_physics_blocker|blocktype=0|origin=-174 4734 366": 1,
        "env_physics_blocker|blocktype=0|origin=-83 2713 129": 1,
        "prop_dynamic|solid=6|model=models/props_exteriors/fence002.mdl|origin=3903 2712 119.181": 1,
        "func_simpleladder|model=*32|origin=1022.32 1342.7 171": 1,
    },
    "cdta_02road.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan.mdl|origin=-2430 -2865 134": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan.mdl|origin=-4566 -4528 144": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/police_car_glass.mdl|origin=-2324 667 -124.727": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/van_glass.mdl|origin=-2205.67 -1326 -16.227": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_82hatchback_glass.mdl|origin=-3295 -4464 148": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan_glass.mdl|origin=-6236 -5015.83 159": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan_glass.mdl|origin=-6719 -5392 147": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan_glass.mdl|origin=-5854 -8531 454": 1,
        "env_physics_blocker|blocktype=0|origin=-9244 -6784 406": 1,
        "env_physics_blocker|blocktype=4|origin=-2952 -334 -67": 1,
        "func_simpleladder|model=*6|origin=0 805 -157": 1,
        "func_simpleladder|model=*36|origin=-2962 -6508 296.91": 1,
        "func_simpleladder|model=*36|origin=-2686 -7043 422.91": 1,
        "func_simpleladder|model=*36|origin=-7202 -10407 453.91": 1,
        "func_simpleladder|model=*33|origin=-6632 890 0": 1,
    },
    "cdta_04onarail.cfg": {
        "prop_physics|solid=6|model=models/props_foliage/tree_trunk_fallen.mdl|origin=2492 2410 910": 1,
        "env_physics_blocker|blocktype=0|origin=-4952 -362 712": 1,
        "env_physics_blocker|blocktype=0|origin=-5168 2142 733": 1,
        "env_physics_blocker|blocktype=0|origin=13592 4614 932": 1,
        "prop_dynamic|solid=6|model=models/props_street/police_barricade2.mdl|origin=-11206 999 649": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=-1989 3439 762": 1,
        "func_simpleladder|model=*102|origin=-9257 -1248 -319.05": 1,
        "func_simpleladder|model=*102|origin=12313 1457 55.94": 1,
    },
    "cdta_05finalroad.cfg": {
        "prop_dynamic|solid=6|model=models/props_rooftop/acvent05.mdl|origin=-11225 -10585 1416": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/urban_hedge_256_128_high.mdl|origin=-13104 -12192 912": 1,
        "func_simpleladder|model=*8|origin=-264.18 -12390.38 35.28": 1,
    },
    "cwm3_drain.cfg": {
        "func_simpleladder|model=*77|origin=-2416 1264 0": 1,
        "func_simpleladder|model=*46|origin=114 506 -16": 1,
        "func_simpleladder|model=*72|origin=2872 -3863 0": 1,
        "func_simpleladder|model=*57|origin=2318 1476 -260": 1,
    },
    "cwm4_building.cfg": {
        "prop_dynamic|solid=6|model=models/props_office/filecabinet01group.mdl|origin=-285 472 768": 1,
        "prop_dynamic|solid=6|model=models/props/cs_militia/boxes_garage_lower.mdl|origin=-475 423 767": 1,
    },
    "daredux_map5_garage_aw.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/taxi_cab.mdl|origin=-984 3054 8": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/utility_truck.mdl|origin=-1260 3803 10": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_82hatchback.mdl|origin=-3532 3866 15": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/police_car.mdl|origin=-2567 4986 152": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_82hatchback_wrecked_glass.mdl|origin=-2221.84 2929.13 18.8438": 1,
        "prop_dynamic|solid=6|model=models/props/cs_militia/boxes_frontroom.mdl|origin=-5155 -3394 16": 1,
    },
    "dprm1_milltown_a.cfg": {
        "func_simpleladder|model=*191|origin=9905.00 2248.00 -88.00": 1,
    },
    "dprm2_sugarmill_a.cfg": {
        "prop_dynamic|solid=6|model=models/props_foliage/urban_tree_giant01.mdl|origin=-1237 -7354 97": 1,
        "func_simpleladder|model=*211|origin=7240 1747 -6.5": 1,
    },
    "dprm3_sugarmill_b.cfg": {
        "prop_dynamic|solid=6|model=models/props_foliage/urban_tree_giant01.mdl|origin=-1237 -7354 97": 1,
        "func_simpleladder|model=*176|origin=3562 8946 -37": 1,
    },
    "dprm4_milltown_b.cfg": {
        "func_simpleladder|model=*64|origin=9905.00 2248.00 -88.00": 1,
    },
    "hf01_theforest.cfg": {
        "prop_dynamic|solid=6|model=models/props_foliage/urban_trees_small01.mdl|origin=-7423 7965 60": 1,
        "prop_dynamic|solid=6|model=models/lostcoast/props_wasteland/rock_coast02c.mdl|origin=-4048 -664 176": 1,
    },
    "hf02_thesteeple.cfg": {
        "prop_dynamic|solid=6|model=models/props_cemetery/cemetery_gate_128.mdl|origin=3442 -1092 229": 1,
        "prop_dynamic|solid=6|model=models/props_mill/pipeset32d_corner128ra.mdl|origin=3388 -1219 143": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan.mdl|origin=-5979 -350.462 -135": 1,
        "prop_dynamic|solid=6|model=models/props_swamp/plank001b_192.mdl|origin=-4833 -859 219": 1,
    },
    "hf03_themansion.cfg": {
        "prop_dynamic|solid=6|model=models/props_unique/wooden_barricade.mdl|origin=-3176 -760 267": 1,
    },
    "hf04_escape.cfg": {
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=65 -10894 -820": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=65 -10766 -820": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=65 -10638 -820": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=65 -10510 -820": 1,
        "prop_dynamic|solid=6|model=models/deadbodies/default/oval_192_b_burnt.mdl|origin=85 -10520 -820": 1,
        "prop_dynamic|solid=6|model=models/deadbodies/default/oval_192_b_burnt.mdl|origin=40 -10700 -820": 1,
        "prop_dynamic|solid=6|model=models/props_crates/static_crate_40.mdl|origin=-52 -9230 -812": 1,
        "prop_dynamic|solid=6|model=models/props_crates/static_crate_40.mdl|origin=-50 -9230 -772": 1,
        "prop_dynamic|solid=6|model=models/props_crates/static_crate_40.mdl|origin=-53 -9235 -732": 1,
        "prop_dynamic|solid=6|model=models/props_unique/wooden_barricade.mdl|origin=115 -9230 -811": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster03b.mdl|origin=-40 -9225 -745": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=-50 -9160 -1045": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=150 -8460 -785": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=150 -8660 -1045": 1,
        "prop_dynamic|solid=6|model=models/props_fairgrounds/traffic_barrel.mdl|origin=102 -8310 -811": 1,
        "prop_dynamic|solid=6|model=models/props_fairgrounds/traffic_barrel.mdl|origin=50 -8220 -811": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster03c.mdl|origin=-50 -4520 -725": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=-100 -4260 -1050": 1,
        "prop_dynamic|solid=6|model=models/props_industrial/warehouse_shelf004.mdl|origin=-105 -4268 -811": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=-130 -2820 -785": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=-130 -2670 -1175": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=10 -2155 -890": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rockcliff_cluster01a.mdl|origin=10 -2225 -1180": 1,
        "prop_dynamic|solid=6|model=models/props_downtown/railing04_256.mdl|origin=-196 -8950 -616": 1,
        "prop_dynamic|solid=6|model=models/props_downtown/railing04_256.mdl|origin=-196 -8649 -616": 1,
        "prop_dynamic|solid=6|model=models/props_downtown/railing04_256.mdl|origin=204 -2593 -616": 1,
        "prop_dynamic|solid=6|model=models/props_downtown/railing04_256.mdl|origin=204 -2293 -616": 1,
    },
    "jsarena201_town.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/bus01_2.mdl|origin=1603 2299 0": 1,
        "prop_dynamic|solid=6|model=models/props_junk/dumpster_2.mdl|origin=767.34 -1430 0.332649": 1,
    },
    "jsarena202_alley.cfg": {
        "prop_dynamic|solid=6|model=models/props_junk/dumpster_2.mdl|origin=3234 -520 0.332653": 1,
        "prop_dynamic|solid=6|model=models/props_highway/bridge_rail_tall_128.mdl|origin=1738 950.564 528": 1,
    },
    "jsarena203_roof.cfg": {
        "prop_dynamic|solid=6|model=models/props_highway/bridge_rail_tall_128.mdl|origin=2863 3641 496": 1,
        "env_physics_blocker|blocktype=0|origin=2558 -64 428": 1,
        "prop_dynamic|solid=6|model=models/props_rooftop/acvent03.mdl|origin=1997 3942 477": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=972 479 620": 1,
        "prop_dynamic|solid=6|model=models/props_office/vending_machine01.mdl|origin=858 481 777": 1,
        "env_physics_blocker|blocktype=0|origin=990 702 711": 1,
    },
    "jsarena204_arena.cfg": {
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=4417 -417 737": 1,
        "prop_dynamic|solid=6|model=models/props_junk/dumpster_2.mdl|origin=3520 -51.8462 0.332653": 1,
    },
    "l4d2_bts03_town.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/van_interior.mdl|origin=-2456 889 8": 1,
    },
    "l4d2_darkblood01_tanker.cfg": {
        "prop_dynamic|solid=6|model=models/props_c17/handrail04_long.mdl|origin=2684 3460 -12": 1,
        "env_physics_blocker|blocktype=0|origin=2216 5368 438": 1,
    },
    "l4d2_darkblood02_engine.cfg": {
        "prop_dynamic|solid=6|model=models/props_swamp/boardwalk_rail_256.mdl|origin=1743 452 -184": 1,
        "prop_dynamic|solid=6|model=models/props_c17/handrail04_long.mdl|origin=2185 3286 -561": 1,
        "prop_dynamic|solid=6|model=models/props/de_nuke/crate_extralarge.mdl|origin=2427 2137 -39": 1,
    },
    "l4d2_darkblood03_platform.cfg": {
        "prop_dynamic|solid=6|model=models/props_c17/handrail04_long.mdl|origin=-409 22.0001 330": 1,
    },
    "l4d2_darkblood04_extraction.cfg": {
        "prop_dynamic|solid=6|model=models/props_unique/spawn_apartment/boxes_rooftop.mdl|origin=501 1072 1132": 1,
        "prop_dynamic|solid=6|model=models/props_mill/pipeset32d_512a.mdl|origin=-432 -200 1007": 1,
    },
    "l4d2_diescraper2_streets_361.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan.mdl|origin=8704 1602 -9": 1,
    },
    "l4d2_diescraper3_mid_361.cfg": {
        "prop_dynamic|solid=6|model=models/props_debris/barricade_short04a.mdl|origin=725 -1411 -1797": 1,
    },
    "l4d2_diescraper4_top_361.cfg": {
        "prop_dynamic|solid=6|model=models/props/cs_militia/boxes_frontroom.mdl|origin=850 817 -128": 1,
    },
    "l4d2_ff01_woods.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan.mdl|origin=-2624 6712 -298": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/exterior_fence002c.mdl|origin=-4680 10188 -744": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/urban_hedge_128_64_high.mdl|origin=-4832 4276 408": 1,
        "prop_dynamic|solid=6|model=models/props_equipment/cargo_container04.mdl|origin=-4408 2948 -24": 1,
        "func_simpleladder|model=*113|origin=-242.00 2306.00 -354.00": 1,
        "func_simpleladder|model=*113|origin=-9067.00 15999.99 -1.00": 1,
        "func_simpleladder|model=*32|origin=582.00 1044.00 168.00": 1,
        "func_simpleladder|model=*146|origin=-1571.00 8157.00 -50.00": 1,
        "func_simpleladder|model=*147|origin=-8787.00 -813.00 -14.00": 1,
        "func_simpleladder|model=*147|origin=-9612.00 7495.99 -2.00": 1,
        "func_simpleladder|model=*83|origin=-997.00 6993.00 126.00": 1,
        "func_simpleladder|model=*83|origin=-929.00 6909.00 0.00": 1,
        "func_simpleladder|model=*34|origin=-9412.00 5503.99 -152.00": 1,
    },
    "l4d2_ff02_factory.cfg": {
        "prop_dynamic|solid=6|model=models/props_junk/dumpster.mdl|origin=-3336 -108 -63.75": 1,
        "prop_dynamic|solid=6|model=models/props_mill/mill_railing_128.mdl|origin=-1449 -448 160": 1,
        "prop_dynamic|solid=6|model=models/props_fortifications/concrete_block001_128_reference.mdl|origin=-463 -440 174": 1,
        "prop_dynamic|solid=6|model=models/props/de_nuke/crate_small.mdl|origin=3480 2184 -448": 1,
        "prop_physics|solid=6|model=models/props/de_prodigy/wood_pallet_01.mdl|origin=2269 1967 -63": 1,
        "prop_dynamic|solid=6|model=models/props_mill/mill_railing_36.mdl|origin=7790 -1874 -638": 1,
        "func_simpleladder|model=*89|origin=5601.00 3828.50 -496.00": 1,
        "func_simpleladder|model=*89|origin=1603.50 4906.00 -432.00": 1,
    },
    "l4d2_ff03_highway.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan.mdl|origin=11478.5 -3616.66 -509.75": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_69sedan.mdl|origin=12732 -1453.32 -500": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_82hatchback.mdl|origin=12286 -674 -511.918": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/taxi_rural.mdl|origin=12076.4 422.372 -511.356": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan.mdl|origin=10715.2 1272.04 -509.75": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/taxi_rural.mdl|origin=10068.6 1660.48 -511.356": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/van.mdl|origin=9192 -4072 -512": 1,
        "prop_dynamic|solid=6|model=models/props_fortifications/concrete_block001_128_reference.mdl|origin=9432 -3784 -512": 1,
        "prop_dynamic|solid=6|model=models/props_fortifications/concrete_wall001_96_reference.mdl|origin=12360 -2288 -512": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/swamp_shrubwall_256a.mdl|origin=8912 2104 -592": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence002_256.mdl|origin=6832 1752 -472": 1,
        "func_simpleladder|model=*34|origin=6497.63 -13835.50 -41.00": 1,
        "func_simpleladder|model=*228|origin=5460.00 -4944.50 -30.00": 1,
        "func_simpleladder|model=*304|origin=7802.00 -4136.00 -272.00": 1,
        "func_simpleladder|model=*188|origin=10912.99 -6852.00 24.00": 1,
        "func_simpleladder|model=*228|origin=8280.50 -4574.50 -90.00": 1,
        "func_simpleladder|model=*126|origin=5193.81 8400.41 -12.00": 1,
        "func_simpleladder|model=*127|origin=-184.00 469.00 0.00": 1,
        "func_simpleladder|model=*199|origin=245.00 -265.00 24.00": 1,
    },
    "l4d2_ff04_plant.cfg": {
        "prop_dynamic|solid=6|model=models/props_pipes/pipeset32d_corner128d_001a.mdl|origin=-3312 -112 -1320": 1,
        "prop_dynamic|solid=6|model=models/props_equipment/cargo_container02.mdl|origin=-2624 -356 -1681": 1,
        "prop_dynamic|solid=6|model=models/props_fortifications/concrete_wall001_96_reference.mdl|origin=-2512 -220 -1679": 1,
        "prop_dynamic|solid=6|model=models/props/cs_office/vending_machine.mdl|origin=-2056 663 -1631": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/hmmwv_supply.mdl|origin=-1840 -866 -1679": 1,
        "func_simpleladder|model=*397|origin=-8124.00 475.99 -372.00": 1,
        "func_simpleladder|model=*208|origin=-3973.00 3323.00 132.00": 1,
        "func_simpleladder|model=*185|origin=-4805.00 428.99 232.00": 1,
        "func_simpleladder|model=*186|origin=-4680.00 -40.00 -14.00": 1,
        "func_simpleladder|model=*186|origin=-2441.00 1879.00 -24.00": 1,
        "func_simpleladder|model=*186|origin=-2439.00 1805.00 -18.00": 1,
        "func_simpleladder|model=*103|origin=-466.00 -1034.00 -4.00": 1,
        "func_simpleladder|model=*208|origin=-7039.00 973.00 -128.00": 1,
        "func_simpleladder|model=*208|origin=-2500.00 -260.00 -536.00": 1,
        "func_simpleladder|model=*303|origin=-11066.00 -2514.00 41.00": 1,
    },
    "l4d2_ff05_station.cfg": {
        "prop_dynamic|solid=6|model=models/props/cs_italy/it_mkt_table2.mdl|origin=-12360 808 -1668": 1,
    },
    "l4d2_vs_stadium2_riverwalk.cfg": {
        "prop_dynamic|solid=6|model=models/props_exteriors/wood_stairs_120_swamp.mdl|origin=-3888 3872 -88": 1,
    },
    "l4d_dbd2dc_anna_is_gone.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan_wrecked.mdl|origin=-417 -1453 -203": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan_wrecked.mdl|origin=-896.409 -110.7 -361.501": 1,
        "env_physics_blocker|blocktype=2|origin=5960 1761 -72": 1,
        "env_physics_blocker|blocktype=0|origin=3452 -2658 4.1": 1,
        "env_physics_blocker|blocktype=0|origin=2976 -1910 -297.5": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_69sedan_glass.mdl|origin=3419 -2917 -224": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_82hatchback_glass.mdl|origin=3077 -1635 -289.373": 1,
        "env_physics_blocker|blocktype=0|origin=-438 5598 -506": 1,
        "env_physics_blocker|blocktype=0|origin=-274 6426 -506": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/van.mdl|origin=2010 -1451 -252": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/rock_cliff01.mdl|origin=5472 312 -246": 1,
        "func_simpleladder|model=*199|origin=-278.5 -7963 381": 1,
        "func_simpleladder|model=*199|origin=-1496 8153.5 -149": 1,
        "func_simpleladder|model=*193|origin=-104.08 4969.40 -7.00": 1,
        "func_simpleladder|model=*193|origin=-7.00 1.00 0.00": 1,
    },
    "l4d_dbd2dc_new_dawn.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/van.mdl|origin=424.932 1088.04 -1279.24": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan_wrecked_glass.mdl|origin=-175.563 2178.54 -957.223": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_95sedan_wrecked.mdl|origin=-278 857 -1171": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/utility_truck_windows.mdl|origin=379.531 -113.624 -953.703": 1,
        "prop_dynamic|solid=6|model=models/props/de_train/acunit1.mdl|origin=-338 427 -1152": 1,
        "func_simpleladder|model=*124|origin=-3 260 0": 1,
    },
    "uf2_rooftops.cfg": {
        "prop_dynamic|solid=6|model=models/props_urban/fence001_256.mdl|origin=-1717 -1566 499": 1,
        "prop_dynamic|solid=6|model=models/props_downtown/railing_frame_154.mdl|origin=-2720.68 -513 352": 1,
        "prop_dynamic|solid=6|model=models/props/de_nuke/truck_nuke.mdl|origin=-2194 -17 0.295519": 1,
        "prop_dynamic|solid=6|model=models/props_downtown/railing01_128.mdl|origin=-3131.1 1290 754.386": 1,
        "env_physics_blocker|blocktype=0|origin=-512 3100 916": 1,
    },
    "uf3_harbor.cfg": {
        "prop_dynamic|solid=6|model=models/props_crates/static_crate_40.mdl|origin=-2252 -5796 16": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_69sedan_glass.mdl|origin=0 -8928 0": 1,
        "prop_dynamic|solid=6|model=models/props_junk/trashdumpster01a.mdl|origin=528 -9563 25": 1,
        "prop_dynamic|solid=6|model=models/props/cs_militia/boxes_garage_lower.mdl|origin=-2137 -7247 224": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/urban_hedge_256_128_high.mdl|origin=-196 -9643 -4": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/rock_coast02g.mdl|origin=3804 -8149 -359": 1,
        "prop_dynamic|solid=6|model=models/props/cs_militia/crate_extralargemill.mdl|origin=1636 -6907 -449": 1,
    },
    "uf4_airfield.cfg": {
        "prop_dynamic|solid=6|model=models/props_mill/pipeset08d_128_001a.mdl|origin=487 -124 292.189": 1,
        "prop_dynamic|solid=6|model=models/props_wasteland/exterior_fence002d.mdl|origin=-580 -446 206": 1,
    },
    "uz_bunker.cfg": {
        "prop_dynamic|solid=6|model=models/props_mill/pipeset08d_512_001a.mdl|origin=-1523 1353 939": 1,
    },
    "uz_crash.cfg": {
        "prop_dynamic|solid=6|model=models/props/de_nuke/crate_small.mdl|origin=6221 1791.54 -63": 1,
    },
    "uz_desert.cfg": {
        "prop_dynamic|solid=6|model=models/from_kit/bigrocks2.mdl|origin=-10748 -295.482 49": 1,
        "prop_physics|solid=|model=models/props_vehicles/pickup_truck_78.mdl|origin=-5942 1982 223": 1,
    },
    "uz_escape.cfg": {
        "prop_dynamic|solid=6|model=models/props/de_nuke/crate_small.mdl|origin=-5590 -418 2.53218": 1,
    },
    "uz_town.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_82hatchback_wrecked.mdl|origin=-1473 504 73": 1,
    },
    "versus_1.cfg": {
        "prop_dynamic|solid=6|model=models/props_cemetery/cemetery_gate_128.mdl|origin=2507 9339 -1818": 1,
        "prop_dynamic|solid=6|model=models/props_cemetery/cemetery_gate_128.mdl|origin=2409 9265 -1890": 1,
        "prop_dynamic|solid=6|model=models/props_debris/barricade_tall01a.mdl|origin=2126 9643 -1758": 1,
        "prop_dynamic|solid=6|model=models/props_cemetery/cemetery_gate_128.mdl|origin=2043 9475 -1956": 1,
        "prop_dynamic|solid=6|model=models/props/de_train/pallet_barrels.mdl|origin=3215 8227 -2104": 1,
    },
    "versus_2.cfg": {
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 2713 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 2969 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 3225 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 3481 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 3737 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 3993 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 4249 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 4505 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 4761 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 5017 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3439 5273 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3569 2582 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=3823 2604 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=4075 2649 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=4327 2694 -1992": 1,
        "prop_dynamic|solid=6|model=models/props_unique/spawn_apartment/boxes_rooftop.mdl|origin=4060 2700 -1992": 1,
        "prop_dynamic|solid=6|model=models/props/cs_militia/crate_extralargemill.mdl|origin=4999 3630 -1880": 1,
    },
    "versus_3.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/train_boxwreck.mdl|origin=9305 3532 -1576": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/ambulance.mdl|origin=9450 2691 -1560": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/army_truck.mdl|origin=9156 4957 -1574": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/urban_trees_dryleaves01.mdl|origin=9272 5125 -1579": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/pickup_truck_2004.mdl|origin=9362 4472 -1461": 1,
        "prop_dynamic|solid=6|model=models/props_street/concertinawire512_rusty.mdl|origin=9891 5143 -1319": 1,
        "prop_dynamic|solid=6|model=models/props_fairgrounds/metal_cart.mdl|origin=10923 4402 -1560": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/airport_fuel_truck.mdl|origin=11874 3653 -1520": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/church_bus01.mdl|origin=11166 2916 -1520": 1,
        "prop_dynamic|solid=6|model=models/props_vehicles/cement_truck01.mdl|origin=11593 4592 -1460": 1,
    },
    "versus_4.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/airport_catering_truck.mdl|origin=13142 3646 -1274": 1,
    },
    "x1m1_cliffs.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/pickup_truck_78_glass.mdl|origin=-413.455 1777.41 321.277": 1,
    },
    "x1m2_path.cfg": {
        "prop_dynamic|solid=6|model=models/props_vehicles/cara_84sedan.mdl|origin=2609.79 8153 -153": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=4226 8656 -209": 1,
        "prop_dynamic|solid=6|model=models/props_foliage/urban_hedge_256_128_high.mdl|origin=3624 9736 -520": 1,
    },
    "x1m4_forest.cfg": {
        "prop_dynamic|solid=6|model=models/props_exteriors/fence002.mdl|origin=-3866 -3550 -761": 1,
        "prop_dynamic|solid=6|model=models/props_urban/fence_cover001_256.mdl|origin=-3311 -5705 -939": 1,
    },
    "x1m5_salvation.cfg": {
        "prop_dynamic|solid=6|model=models/props_foliage/swamp_shrubwall_block_256.mdl|origin=6265 -2083 -1081.21": 1,
    },
}


def strip_generated_block(text: str) -> str:
    if not text.startswith(BEGIN_PREFIX):
        return text
    idx = text.find(END_MARKER)
    if idx < 0:
        return text
    pos = idx + len(END_MARKER)
    if pos < len(text) and text[pos] not in "\r\n":
        return text
    while pos < len(text) and text[pos] in "\r\n":
        if text[pos] == "\r" and pos + 1 < len(text) and text[pos + 1] == "\n":
            pos += 2
            break
        pos += 1
        break
    return text[pos:]


def parse_stripper_adds(text: str) -> list[dict[str, str]]:
    """Parse top-level Stripper add: { ... } entity property dicts."""
    clean_chars: list[str] = []
    i = 0
    n = len(text)
    in_quote = False
    while i < n:
        ch = text[i]
        if in_quote:
            clean_chars.append(ch)
            if ch == '"':
                in_quote = False
            i += 1
        elif ch == '"':
            in_quote = True
            clean_chars.append(ch)
            i += 1
        elif ch == ";":
            end = text.find("\n", i)
            if end == -1:
                break
            i = end
        elif text.startswith("//", i):
            end = text.find("\n", i)
            if end == -1:
                break
            i = end
        else:
            clean_chars.append(ch)
            i += 1

    clean = "".join(clean_chars)
    adds: list[dict[str, str]] = []
    i = 0
    n = len(clean)

    def skip_ws(pos: int) -> int:
        while pos < n and clean[pos] in " \t\r\n":
            pos += 1
        return pos

    def read_tok(pos: int) -> tuple[str | None, int]:
        pos = skip_ws(pos)
        if pos >= n:
            return None, pos
        if clean[pos] == '"':
            pos += 1
            start = pos
            while pos < n and clean[pos] != '"':
                pos += 1
            return clean[start:pos], pos + 1
        if clean[pos] in "{}":
            return clean[pos], pos + 1
        start = pos
        while pos < n and clean[pos] not in " \t\r\n{}":
            pos += 1
        return clean[start:pos], pos

    while i < n:
        i = skip_ws(i)
        if i >= n:
            break
        tok, i = read_tok(i)
        if tok and tok.lower() == "add:":
            nxt, k = read_tok(i)
            if nxt == "{":
                i = k
                kv: dict[str, str] = {}
                while i < n:
                    key, i = read_tok(i)
                    if key is None or key == "}":
                        break
                    if key == "{":
                        depth = 1
                        while i < n and depth > 0:
                            t2, i = read_tok(i)
                            if t2 == "{":
                                depth += 1
                            elif t2 == "}":
                                depth -= 1
                        continue
                    val, i = read_tok(i)
                    if val is None or val == "}":
                        break
                    kv[key.lower()] = val
                adds.append(kv)
        elif tok == "{":
            depth = 1
            while i < n and depth > 0:
                t2, i = read_tok(i)
                if t2 == "{":
                    depth += 1
                elif t2 == "}":
                    depth -= 1

    return adds


def block_signature(kv: dict[str, str]) -> str | None:
    cn = kv.get("classname", "").lower()
    m = kv.get("model", "")
    o = kv.get("origin", "")
    bt = kv.get("blocktype", "")
    sol = kv.get("solid", "")

    if cn in FORBIDDEN_UNCONDITIONAL_CLASSES:
        return f"{cn}|model={m}|origin={o}"
    if cn in PLAYER_BLOCKER_CLASSES and bt != "1":
        return f"{cn}|blocktype={bt}|origin={o}"
    if cn in PROP_CLASSES and sol != "0":
        return f"{cn}|solid={sol}|model={m}|origin={o}"
    return None


def main() -> int:
    violations: list[str] = []

    res = subprocess.run(
        [sys.executable, str(EXPAND_SCRIPT), "--check"],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        msg = res.stderr.strip() or res.stdout.strip() or "expand_global_filters.py --check failed"
        violations.append(f"global_filters check failed: {msg}")

    nav_scripts = (
        [p.name.lower() for p in NAV_FIXES_DIR.rglob("*") if p.is_file()]
        if NAV_FIXES_DIR.is_dir()
        else []
    )
    anne_nav_files = (
        {p.stem.lower() for p in ANNE_NAV_DIR.rglob("*.nav") if p.is_file()}
        if ANNE_NAV_DIR.is_dir()
        else set()
    )

    custom_count = 0
    for cfg in sorted(MAPS_DIR.glob("*.cfg")):
        if OFFICIAL_MAP_RE.match(cfg.name):
            continue
        custom_count += 1
        stem_lower = cfg.stem.lower()
        nav_fix_re = re.compile(rf"^{re.escape(stem_lower)}(?:_navfixes)?\.nut$")
        has_nav = (
            stem_lower in anne_nav_files
            or any(nav_fix_re.match(script_name) for script_name in nav_scripts)
        )
        if has_nav:
            continue

        body = strip_generated_block(cfg.read_text(encoding="utf-8", errors="replace"))
        adds = parse_stripper_adds(body)
        found_sigs: Counter[str] = Counter()
        for kv in adds:
            sig = block_signature(kv)
            if sig is not None:
                found_sigs[sig] += 1

        allowed = GRANDFATHERED_CUSTOM_MAP_BLOCKS.get(cfg.name, {})
        for sig, count in sorted(found_sigs.items()):
            allowed_count = allowed.get(sig, 0)
            if count > allowed_count:
                violations.append(
                    f"cfg/stripper/zonemod_anne/maps/{cfg.name}: "
                    f"forbidden custom-map add: entity without matching nav_fixes ({sig})"
                )

    if violations:
        print("Stripper Anne policy violations:", file=sys.stderr)
        for v in violations:
            print(f"  {v}", file=sys.stderr)
        return 1

    print(
        f"Stripper Anne policy passed (global_filters synced, {custom_count} custom maps verified)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
