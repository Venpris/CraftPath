# Minimal parser for Lua table constructors as used by plain data files.
import re

TOKEN = re.compile(r"""
    \s*(?:
      (?P<comment>--[^\n]*)
    | (?P<num>-?\d+(?:\.\d+)?)
    | (?P<str>"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')
    | (?P<ident>[A-Za-z_][A-Za-z0-9_.]*)
    | (?P<punct>[{}=,;\[\]])
    )""", re.X)


class Ident(str):
    """A bare identifier / dotted reference such as ns.L.FACTION_93."""


def tokenize(text):
    pos, out = 0, []
    while True:
        m = TOKEN.match(text, pos)
        if not m:
            if text[pos:].strip():
                raise ValueError("bad lua at %d: %r" % (pos, text[pos:pos + 40]))
            return out
        pos = m.end()
        if m.group("comment") is not None:
            continue
        if m.group("num") is not None:
            s = m.group("num")
            out.append(("num", float(s) if "." in s else int(s)))
        elif m.group("str") is not None:
            out.append(("str", bytes(m.group("str")[1:-1], "utf-8").decode("unicode_escape").encode("latin-1").decode("utf-8")))
        elif m.group("ident") is not None:
            out.append(("ident", m.group("ident")))
        else:
            out.append(("punct", m.group("punct")))


def parse_value(toks, i):
    kind, val = toks[i]
    if kind == "num" or kind == "str":
        return val, i + 1
    if kind == "ident":
        if val == "true":
            return True, i + 1
        if val == "false":
            return False, i + 1
        if val == "nil":
            return None, i + 1
        return Ident(val), i + 1
    if (kind, val) == ("punct", "{"):
        return parse_table(toks, i)
    raise ValueError("unexpected token %r" % (toks[i],))


def parse_table(toks, i):
    assert toks[i] == ("punct", "{")
    i += 1
    keyed, positional = {}, []
    while toks[i] != ("punct", "}"):
        if toks[i][0] == "ident" and toks[i + 1] == ("punct", "="):
            key = toks[i][1]
            val, i = parse_value(toks, i + 2)
            keyed[key] = val
        elif toks[i] == ("punct", "["):
            key = toks[i + 1][1]
            assert toks[i + 2] == ("punct", "]") and toks[i + 3] == ("punct", "=")
            val, i = parse_value(toks, i + 4)
            keyed[key] = val
        else:
            val, i = parse_value(toks, i)
            positional.append(val)
        if toks[i] in (("punct", ","), ("punct", ";")):
            i += 1
    i += 1
    if keyed and positional:
        for n, v in enumerate(positional, 1):
            keyed[n] = v
        return keyed, i
    return (keyed if keyed else positional), i


def parse_first_table(text, start_marker):
    """Parse the table constructor that follows start_marker in text."""
    k = text.index(start_marker)
    brace = text.index("{", k)
    toks = tokenize(text[brace:])
    val, _ = parse_table(toks, 0)
    return val
