# Shared loader for the verified Wowhead payloads (see extract.py).
import os

PROFS = {
    "alchemy": 171,
    "blacksmithing": 164,
    "cooking": 185,
    "enchanting": 333,
    "engineering": 202,
    "firstaid": 129,
    "leatherworking": 165,
    "mining": 186,
    "tailoring": 197,
}

SRC = {1: "C", 2: "D", 4: "Q", 5: "V", 6: "T", 16: "D", 21: "D"}


def num(s, default=0):
    return int(s) if s not in ("", None) else default


def load(raw_dir):
    """Returns (recipes_by_skill, items) where items[id] = dict(sell, buy, name)."""
    recipes = {}
    items = {}
    for name, skill in PROFS.items():
        payload = open(os.path.join(raw_dir, name + ".txt"), encoding="utf-8").read()
        recs, its, outs = payload.split("#")
        lst = []
        for rec in recs.split(";"):
            if not rec:
                continue
            f = rec.split(",")
            f += [""] * (12 - len(f))
            learn, yellow, grey = int(f[1]), int(f[2]), int(f[3])
            nsk = num(f[10], 1)
            green = f[11]
            # Wowhead clamps the yellow threshold to the learn level and shows 0
            # when there is no yellow range; green is the true midpoint between
            # the real low threshold and grey, so recover low from it.
            low = 2 * int(green) - grey if green != "" else yellow
            reagents = []
            for r in f[9].split("."):
                if not r:
                    continue
                if "*" in r:
                    i, q = r.split("*")
                    reagents.append((int(i), int(q)))
                else:
                    reagents.append((int(r), 1))
            lst.append({
                "spell": int(f[0]), "learn": learn, "low": low, "grey": grey, "nsk": nsk,
                "create": num(f[4]), "min": num(f[5], 1), "max": num(f[6], 1),
                "wsrc": [int(x) for x in f[7].split(".") if x],
                "cost": num(f[8], None) if f[8] != "" else None,
                "reagents": reagents,
            })
        recipes[skill] = lst
        for it in its.split("|"):
            if not it:
                continue
            i, sell, buy, nm = it.split("~", 3)
            items[int(i)] = {"sell": int(sell), "buy": int(buy) if buy else None, "name": nm}
        for o in outs.split("."):
            if not o:
                continue
            i, sell = o.split("*")
            items.setdefault(int(i), {"sell": int(sell), "buy": None, "name": None})
    return recipes, items
