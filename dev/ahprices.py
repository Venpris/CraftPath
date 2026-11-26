# Reads Auctionator's saved price database (CBOR inside a Lua string) and prints the current
# price of the item IDs given on the command line, per market.
# Usage: python -I ahprices.py <Auctionator.lua> <itemID> [itemID ...]
#        python -I ahprices.py <Auctionator.lua> --dump <market> <out.txt>   (id:price per line)
import sys

path = sys.argv[1]
data = open(path, "rb").read()


def lua_string_at(buf, start):
    """Decodes the Lua double-quoted string whose opening quote is at buf[start]."""
    out = bytearray()
    i = start + 1
    n = len(buf)
    while i < n:
        c = buf[i]
        if c == 0x22:  # closing quote
            return bytes(out), i + 1
        if c == 0x5C:  # backslash
            d = buf[i + 1]
            if 0x30 <= d <= 0x39:
                j = i + 1
                digits = b""
                while j < n and len(digits) < 3 and 0x30 <= buf[j] <= 0x39:
                    digits += bytes([buf[j]])
                    j += 1
                out.append(int(digits))
                i = j
                continue
            mapping = {0x6E: 0x0A, 0x72: 0x0D, 0x74: 0x09, 0x61: 0x07, 0x62: 0x08, 0x66: 0x0C, 0x76: 0x0B}
            if d == 0x0D and buf[i + 2] == 0x0A:  # backslash + CRLF line break
                out.append(0x0A)
                i += 3
                continue
            out.append(mapping.get(d, d))
            i += 2
            continue
        out.append(c)
        i += 1
    raise ValueError("unterminated string")


def cbor(buf, i):
    b = buf[i]
    major, info = b >> 5, b & 0x1F
    i += 1
    if info < 24:
        val = info
    elif info == 24:
        val = buf[i]; i += 1
    elif info == 25:
        val = int.from_bytes(buf[i:i + 2], "big"); i += 2
    elif info == 26:
        val = int.from_bytes(buf[i:i + 4], "big"); i += 4
    elif info == 27:
        val = int.from_bytes(buf[i:i + 8], "big"); i += 8
    else:
        raise ValueError("unsupported CBOR info %d at %d" % (info, i))
    if major == 0:
        return val, i
    if major == 1:
        return -1 - val, i
    if major in (2, 3):
        return buf[i:i + val].decode("utf-8", "replace"), i + val
    if major == 4:
        arr = []
        for _ in range(val):
            v, i = cbor(buf, i)
            arr.append(v)
        return arr, i
    if major == 5:
        m = {}
        for _ in range(val):
            k, i = cbor(buf, i)
            v, i = cbor(buf, i)
            m[k] = v
        return m, i
    if major == 7:
        if info == 26:
            import struct
            return struct.unpack(">f", val.to_bytes(4, "big"))[0], i
        if info == 27:
            import struct
            return struct.unpack(">d", val.to_bytes(8, "big"))[0], i
        return {20: False, 21: True, 22: None}.get(info, val), i
    raise ValueError("unsupported CBOR major %d" % major)


markets = {}
start = data.find(b"AUCTIONATOR_PRICE_DATABASE")
end = data.find(b"\nAUCTIONATOR_", start + 10)
section = data[start:end if end > 0 else len(data)]
pos = 0
while True:
    k = section.find(b'\n["', pos)
    if k < 0:
        break
    close = section.find(b'"] = ', k + 3)
    name = section[k + 3:close].decode("utf-8", "replace")
    valstart = close + 5
    if section[valstart] == 0x22:
        raw, after = lua_string_at(section, valstart)
        db, _ = cbor(raw, 0)
        markets[name] = db
        pos = after
    else:
        pos = valstart

if len(sys.argv) > 2 and sys.argv[2] == "--dump":
    db = markets[sys.argv[3]]
    with open(sys.argv[4], "w", encoding="utf-8") as f:
        for key, entry in db.items():
            if key.isdigit() and isinstance(entry, dict) and isinstance(entry.get("m"), int):
                days = [int(d) for d in (entry.get("h") or {}).keys() if str(d).isdigit()]
                f.write("%s:%d:%d\n" % (key, entry["m"], max(days) if days else 0))
    print("dumped", sys.argv[3])
    sys.exit(0)

ids = sys.argv[2:]
for name, db in markets.items():
    latest = 0
    for entry in db.values():
        if isinstance(entry, dict):
            for d in (entry.get("h") or {}).keys():
                if str(d).isdigit():
                    latest = max(latest, int(d))
    print("== %s: %d items, latest scan day %d" % (name, len(db), latest))
    for item in ids:
        e = db.get(item)
        if e is None:
            print("   %-7s no price" % item)
        else:
            days = sorted(int(d) for d in (e.get("h") or {}).keys() if str(d).isdigit())
            print("   %-7s %9d copper  last seen day %s" % (item, e.get("m", 0), days[-1] if days else "?"))
