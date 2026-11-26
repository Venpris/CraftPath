# Builds CraftPath's Data/*.lua from:
#   - the verified Wowhead (WoW Forever) profession listviews  -> thresholds, reagents, outputs
#   - WhatsTraining's Camelot recipe tables (MIT)               -> where each recipe comes from
# Usage: python -I gen.py <raw_dir> <whatstraining_dir> <out_dir> <tools_dir>
import sys
import os
import glob
import re

sys.path.insert(0, sys.argv[4])
import rawdata  # noqa: E402
import luatab   # noqa: E402

RAW, WT_DIR, OUT = sys.argv[1], sys.argv[2], sys.argv[3]

PROF_FILES = {
    171: "Alchemy", 164: "Blacksmithing", 185: "Cooking", 333: "Enchanting", 202: "Engineering",
    129: "FirstAid", 165: "Leatherworking", 186: "Mining", 197: "Tailoring",
}

# Reagents sold by vendors in unlimited supply: itemID -> base price in copper.
# "verified" rows were read from Wowhead's sold-by tables for WoW Forever (stock = unlimited,
# price = the most common vendor price). "assumed" rows are standard Classic trade supplies
# whose sold-by table could not be read; they use the item's base buy price. Either kind is
# overridden in game by whatever a vendor actually charges once the player opens one.
VENDOR_VERIFIED = {
    159: 25, 1179: 131, 1205: 500, 1645: 2000, 1708: 1000, 2320: 10, 2321: 100, 2324: 25,
    2325: 1000, 2594: 1578, 2596: 126, 2604: 50, 2605: 100, 2678: 10, 2686: 52, 2692: 40,
    2723: 52, 2880: 100, 2894: 52, 3371: 20, 3372: 200, 3466: 2000, 3713: 160, 3857: 500,
    4289: 50, 8925: 2500, 18256: 30000, 18567: 150000, 10284: 200, 272941: 200000, 247786: 10,
    # second pass
    4291: 500, 4340: 350, 4341: 500, 4342: 2500, 4399: 200, 4400: 2000, 4470: 38, 4536: 26,
    4605: 125, 6217: 124, 6260: 50, 6261: 1000, 6530: 100,
    # third pass
    8343: 2000, 14341: 5000, 10290: 2500, 10647: 2000, 10648: 500, 11291: 4736, 17034: 200,
    17035: 400, 8766: 4000,
}
# Wowhead lists what one purchase costs, and these are sold five at a time, so the figures
# above are per stack of five. Per-unit prices, confirmed in game for all but Imbued Vial and
# Red-speckled Mushroom (same vendors, same stack size in Classic):
PER_UNIT = {
    3371: 4, 3372: 40, 8925: 500, 18256: 6000,                  # vials
    159: 5, 1179: 25, 1205: 100, 1708: 200, 1645: 400, 8766: 800,  # drinks
    2678: 2, 4536: 5, 4605: 25,                                 # Mild Spices, apple, mushroom
}
VENDOR_VERIFIED.update(PER_UNIT)

# New Forever reagents each sold by a single vendor at a premium; a price ceiling, not the
# usual way to get them.
VENDOR_SINGLE = {
    238737: 10526, 249391: 47500, 249399: 47500, 249424: 190000, 249425: 190000,
    249426: 475000, 249427: 47500, 249428: 190000, 249429: 475000, 249274: 475000,
    248819: 475000, 248820: 475000, 248822: 475000,
    12363: 475000, 13468: 475000,  # Arcane Crystal, Black Lotus
}
# Who sells them: itemID -> (npc name, npc id, area id or 0 when Wowhead lists no zone)
VENDOR_SINGLE_NPC = {238737: ("Fizzlefuse", 240654, 0)}
for _item in (249391, 249399, 249424, 249425, 249426, 249427, 249428, 249429, 249274, 248819, 248820, 248822,
              12363, 13468):
    VENDOR_SINGLE_NPC[_item] = ("Mister Graphed", 263384, 16591)
# Checked and NOT sold in unlimited supply (limited vendor stock only), so priced from the
# auction house: 4304 4357 4361 4363 4364 4371 4382 4389 4404 4603 6289 6303 6308 6362
# 7076 7078 7080 7082 8170 8845 8846 8959 9260 10938 10940 11382 12810 13444 13463 13464
# 14256 14530 17010 17011 17012, plus the herbs, leathers, potions and scrolls from the
# first pass.
# Left out on purpose: Holiday Spices 17194 (10c), Holiday Spirits 17196 (50c) and Snowball
# 17202 (10c) are sold in unlimited supply but only by the six Winter Veil vendors, so a fixed
# price would be wrong for most of the year. The addon picks them up when you open one.
VENDOR_ASSUMED = []  # nothing left unverified

RANK_CAP = {"Apprentice": 75, "Journeyman": 150, "Expert": 225, "Artisan": 300}

recipes, items = rawdata.load(RAW)

# Vendor prices of recipe items, from Wowhead's recipe item lists (raw/rp*.txt: "itemID:copper,")
recipe_prices = {}
for _path in glob.glob(os.path.join(RAW, "rp*.txt")):
    for _part in open(_path, encoding="utf-8").read().split(","):
        if _part:
            _id, _price = _part.split(":")
            recipe_prices[int(_id)] = int(_price)
used_teach = set()

wt = {}
for path in glob.glob(os.path.join(WT_DIR, "Crafting", "Recipes", "Camelot", "*.lua")):
    text = open(path, encoding="utf-8").read()
    skill = int(text.split("ns.Recipes[")[1].split("]")[0])
    wt[skill] = luatab.parse_first_table(text, "ns.Recipes[")

# enUS faction names (first locale block of the fallbacks file)
factions = {}
fb = open(os.path.join(WT_DIR, "LocalizationFallbacks.lua"), encoding="utf-8").read()
for m in re.finditer(r'FACTION_(\d+)\s*=\s*"([^"]*)"', fb):
    factions.setdefault(int(m.group(1)), m.group(2))

SRC_LETTER = {"trainer": "T", "vendor": "V", "drop": "D", "quest": "Q", "crafted": "C",
              "world_object": "O", "discovery": "I"}
ORDER = "TVQDCOI"


def side(v):
    return {"Alliance": "A", "Horde": "H"}.get(v, "")


stats = {"total": 0, "skipped": 0, "unverified": 0, "approx": 0}
used_items = set()
used_factions = set()
out_recipes = {}
ranks = {}

for skill, lst in sorted(recipes.items()):
    w = {e["spell"]: e for e in wt.get(skill, [])}
    ranks[skill] = sorted(
        ((e["skill"], e["rank"], e.get("cost") or 0, e.get("level") or 0)
         for e in wt.get(skill, []) if e.get("rank") in RANK_CAP), key=lambda t: t[0])
    lines = []
    for r in sorted(lst, key=lambda r: (r["learn"], r["spell"])):
        e = w.get(r["spell"])
        unknown_reagent = any(items.get(i, {}).get("name") in (None, "?") for i, _ in r["reagents"])
        flags = ""
        if e is None:
            # Not in the curated Forever list: keep only if Wowhead knows a source and every
            # reagent, and it is not a leftover from another season's ID range.
            if not r["wsrc"] or unknown_reagent or 400000 <= r["spell"] < 500000 or not r["reagents"]:
                stats["skipped"] += 1
                continue
            flags += "?"
            stats["unverified"] += 1
            src = "".join(sorted(set(rawdata.SRC.get(x, "") for x in r["wsrc"]), key=ORDER.index))
            learn = r["learn"]
            teach, vendors, rep, favor, quests = "", "", "", "", ""
        else:
            if not r["reagents"]:
                stats["skipped"] += 1
                continue
            srcs = e.get("source") or []
            if not srcs:
                src = "S"  # known from the start / taught with the profession
                learn = max(1, e.get("skill") or 1)
            else:
                src = "".join(sorted(set(SRC_LETTER[s] for s in srcs), key=ORDER.index))
                learn = e.get("skill") or r["learn"]
                if learn != r["learn"]:
                    learn = min(learn, r["learn"])
                    flags += "~"
                    stats["approx"] += 1
            teach = str(e.get("teach") or "")
            if e.get("teach"):
                used_teach.add(e["teach"])
            if e.get("bound"):
                flags += "B"
            s = side(e.get("side") or e.get("faction"))
            flags += s
            vl = []
            for v in e.get("vendors") or []:
                area = v.get("area") or (v.get("areas") or [0])[0]
                vl.append("%d:%d:%s" % (v["npc"], area, side(v.get("faction"))))
            vendors = ",".join(vl)
            rp = e.get("reputation") or []
            rl = []
            for k in range(0, len(rp), 3):
                rl.append("%d:%d" % (rp[k], rp[k + 1]))
                used_factions.add(rp[k])
            rep = ",".join(rl)
            favor = str(e.get("merchantFavor") or "")
            quests = ",".join("%d:%d:%s:%d" % (q["id"], q.get("area") or 0, side(q.get("faction")), q.get("level") or 0)
                              for q in e.get("quests") or [])
        low, grey = r["low"], r["grey"]
        cost = r["cost"] if r["cost"] is not None else (e.get("cost") if e else None)
        reag = ",".join("%d:%d" % (i, q) for i, q in r["reagents"])
        for i, _ in r["reagents"]:
            used_items.add(i)
        if r["create"]:
            used_items.add(r["create"])
        fields = [r["spell"], learn, low, grey, r["nsk"] if r["nsk"] != 1 else "", r["create"] or "",
                  r["min"] if r["min"] != 1 else "", r["max"] if r["max"] != 1 else "", reag, src,
                  cost if cost is not None else "", teach, flags, vendors, rep, favor, quests]
        line = ";".join(str(x) for x in fields).rstrip(";")
        lines.append(line)
        stats["total"] += 1
    out_recipes[skill] = lines

os.makedirs(OUT, exist_ok=True)
HEADER = ("-- GENERATED FILE - do not edit by hand.\n"
          "-- Recipe thresholds, reagents and outputs: Wowhead's WoW Forever database (wowhead.com/forever).\n"
          "-- Recipe sources (trainers, vendors, quests, reputation): WhatsTraining by Sveng, MIT License.\n")

for skill, lines in out_recipes.items():
    with open(os.path.join(OUT, "Recipes_%s.lua" % PROF_FILES[skill]), "w", encoding="utf-8", newline="\n") as f:
        f.write(HEADER)
        f.write("-- Fields: spell;learn;low;grey;skillups;item;min;max;reagents;sources;trainCost;teachItem;flags;vendors;reputation;favor;quests\n")
        f.write("local _, ns = ...\n")
        f.write("ns.Data.recipes[%d] = [[\n" % skill)
        f.write("\n".join(lines))
        f.write("\n]]\n")

with open(os.path.join(OUT, "Items.lua"), "w", encoding="utf-8", newline="\n") as f:
    f.write(HEADER)
    f.write("local _, ns = ...\n\n")
    f.write("-- Vendor sell value in copper for every reagent and crafted item: \"id:price,\"\n")
    sell = ",".join("%d:%d" % (i, items[i]["sell"]) for i in sorted(used_items) if i in items and items[i]["sell"] > 0)
    f.write('ns.Data.sellPrices = "%s"\n\n' % sell)
    f.write("-- Reagents vendors sell in unlimited supply: [itemID] = copper. See gen notes in README.\n")
    f.write("ns.Data.vendorBuy = {\n")
    for i, p in sorted(VENDOR_VERIFIED.items()):
        if i in used_items:
            f.write("  [%d] = %d, -- %s\n" % (i, p, items[i]["name"]))
    for i in VENDOR_ASSUMED:
        if i in used_items and items[i]["buy"]:
            f.write("  [%d] = %d, -- %s (base price assumed)\n" % (i, items[i]["buy"], items[i]["name"]))
    f.write("}\n\n")
    f.write("-- What vendors charge for recipe items: \"itemID:copper,\"\n")
    f.write('ns.Data.recipePrices = "%s"\n\n' % ",".join(
        "%d:%d" % (i, recipe_prices[i]) for i in sorted(used_teach) if i in recipe_prices))
    f.write("-- New reagents sold by a single special vendor at a premium (price ceiling only).\n")
    f.write("ns.Data.vendorPremium = {\n")
    for i, p in sorted(VENDOR_SINGLE.items()):
        if i in used_items:
            f.write("  [%d] = %d, -- %s\n" % (i, p, items[i]["name"]))
    f.write("}\n\n")
    f.write("-- Who sells the premium reagents: [itemID] = { npc name, npc id, area id (0 = unknown) }\n")
    f.write("ns.Data.premiumVendor = {\n")
    for i, (npc_name, npc_id, area) in sorted(VENDOR_SINGLE_NPC.items()):
        if i in used_items:
            f.write('  [%d] = { "%s", %d, %d },\n' % (i, npc_name, npc_id, area))
    f.write("}\n\n")
    f.write("-- English reagent names, used only until the game client has the item cached.\n")
    f.write("ns.Data.itemNames = {\n")
    for i in sorted(used_items):
        nm = items.get(i, {}).get("name")
        if nm and nm != "?":
            f.write('  [%d] = "%s",\n' % (i, nm.replace("\\", "").replace('"', '\\"')))
    f.write("}\n")

with open(os.path.join(OUT, "Meta.lua"), "w", encoding="utf-8", newline="\n") as f:
    f.write(HEADER)
    f.write("local _, ns = ...\n\n")
    f.write("-- Profession rank training: { requiredSkill, rankName, cost (copper), requiredLevel, skillCap }\n")
    f.write("ns.Data.ranks = {\n")
    for skill, rl in sorted(ranks.items()):
        f.write("  [%d] = {" % skill)
        f.write(", ".join('{ %d, "%s", %d, %d, %d }' % (s, n, c, lv, RANK_CAP[n]) for s, n, c, lv in rl))
        f.write("},\n")
    f.write("}\n\n")
    f.write("-- Fallback English faction names for reputation-gated recipes.\n")
    f.write("ns.Data.factionNames = {\n")
    for fid in sorted(used_factions):
        f.write('  [%d] = "%s",\n' % (fid, factions.get(fid, "Faction %d" % fid)))
    f.write("}\n")

print(stats)
print({PROF_FILES[k]: len(v) for k, v in out_recipes.items()})
print("items", len(used_items), "factions", sorted(used_factions))
print("ranks", ranks)
missing_vendor = [i for i in list(VENDOR_VERIFIED) + VENDOR_ASSUMED + list(VENDOR_SINGLE) if i not in used_items]
print("vendor ids not used as reagents/outputs:", missing_vendor)
print("recipe items priced:", len([i for i in used_teach if i in recipe_prices]), "of", len(used_teach))
