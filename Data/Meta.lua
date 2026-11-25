-- GENERATED FILE - do not edit by hand.
-- Recipe thresholds, reagents and outputs: Wowhead's WoW Forever database (wowhead.com/forever).
-- Recipe sources (trainers, vendors, quests, reputation): WhatsTraining by Sveng, MIT License.
local _, ns = ...

-- Profession rank training: { requiredSkill, rankName, cost (copper), requiredLevel, skillCap }
ns.Data.ranks = {
  [129] = {{ 50, "Journeyman", 500, 0, 150 }, { 125, "Expert", 0, 0, 225 }, { 225, "Artisan", 0, 35, 300 }},
  [164] = {{ 50, "Journeyman", 500, 10, 150 }, { 125, "Expert", 5000, 20, 225 }, { 200, "Artisan", 50000, 35, 300 }},
  [165] = {{ 50, "Journeyman", 500, 10, 150 }, { 125, "Expert", 5000, 20, 225 }, { 200, "Artisan", 50000, 35, 300 }},
  [171] = {{ 50, "Journeyman", 500, 10, 150 }, { 125, "Expert", 5000, 20, 225 }, { 200, "Artisan", 50000, 35, 300 }},
  [185] = {{ 50, "Journeyman", 500, 0, 150 }, { 125, "Expert", 0, 0, 225 }, { 225, "Artisan", 0, 35, 300 }},
  [186] = {{ 50, "Journeyman", 500, 0, 150 }, { 125, "Expert", 5000, 0, 225 }, { 200, "Artisan", 50000, 0, 300 }},
  [197] = {{ 50, "Journeyman", 500, 10, 150 }, { 125, "Expert", 5000, 20, 225 }, { 200, "Artisan", 50000, 35, 300 }},
  [202] = {{ 50, "Journeyman", 500, 10, 150 }, { 125, "Expert", 5000, 20, 225 }, { 200, "Artisan", 50000, 35, 300 }},
  [333] = {{ 50, "Journeyman", 500, 10, 150 }, { 125, "Expert", 5000, 20, 225 }, { 200, "Artisan", 50000, 35, 300 }},
}

-- Fallback English faction names for reputation-gated recipes.
ns.Data.factionNames = {
  [59] = "Thorium Brotherhood",
  [92] = "Gelkis Clan Centaur",
  [93] = "Magram Clan Centaur",
  [270] = "Zandalar Tribe",
  [529] = "Argent Dawn",
  [576] = "Timbermaw Hold",
  [609] = "Cenarion Circle",
  [910] = "Brood of Nozdormu",
  [2586] = "Azeroth Commerce Authority",
  [2587] = "Durotar Supply and Logistics",
  [2740] = "Kirin Tor",
  [2747] = "Barkskin Burrow",
  [2758] = "Nightclaw Druids",
  [2787] = "Earthen Ring",
}
