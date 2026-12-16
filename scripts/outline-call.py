#!/usr/bin/env python3
"""Moves a stretch of one function of a wasm module into a function of its own.

The SMP kernel's build inlines kw_run into user_mode_loop, so it has no kw_run a
host can put its own guest CPU in place of. This takes the inlined body back out:

  outline-call.py IN OUT --func user_mode_loop --start 0x206d0 --end 0x2909b \
      --params 3,0 --result 61 --name kw_run

replaces the code from file offset START up to END (both at instruction
boundaries of FUNC) with a call to a new function NAME. The locals PARAMS become
the new function's parameters, in that order, and the local RESULT gets its
return value. The stretch must be one: no branch leaves it, and by liveness over
the whole function it reads no other local set before it and sets no local but
RESULT that is read after it. Anything else is an error, so a kernel built
differently fails here instead of running wrong.
"""
import argparse
import sys

# ---- LEB128 -------------------------------------------------------------------

def uleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            return r, p

def sleb(b, p):
    r = s = 0
    while True:
        x = b[p]; p += 1
        r |= (x & 0x7f) << s; s += 7
        if x < 0x80:
            if x & 0x40:
                r -= 1 << s
            return r, p

def enc_u(v):
    out = bytearray()
    while True:
        x = v & 0x7f; v >>= 7
        if v:
            out.append(x | 0x80)
        else:
            out.append(x)
            return bytes(out)

def enc_name(s):
    e = s.encode()
    return enc_u(len(e)) + e

# ---- instructions --------------------------------------------------------------

MEMARG = set(range(0x28, 0x3f))
U1 = {0x0c, 0x0d, 0x10, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0xd2}
BLOCK = {0x02, 0x03, 0x04}

def memarg(b, p):
    align, p = uleb(b, p)
    if align & 0x40:  # multi-memory: memory index
        _, p = uleb(b, p)
    _, p = uleb(b, p)
    return p

def decode(b, p, end):
    """Yields (offset, opcode, immediates) from p to end; opcode is an int, or (prefix, sub)."""
    while p < end:
        at = p
        op = b[p]; p += 1
        imm = None
        if op in BLOCK:
            if b[p] == 0x40 or b[p] in (0x7f, 0x7e, 0x7d, 0x7c, 0x7b, 0x70, 0x6f):
                p += 1
            else:
                _, p = sleb(b, p)
        elif op in U1:
            imm, p = uleb(b, p)
        elif op == 0x0e:
            n, p = uleb(b, p)
            imm = []
            for _ in range(n + 1):
                x, p = uleb(b, p)
                imm.append(x)
        elif op == 0x11:
            _, p = uleb(b, p)
            _, p = uleb(b, p)
        elif op in MEMARG:
            p = memarg(b, p)
        elif op in (0x3f, 0x40):
            _, p = uleb(b, p)
        elif op == 0x41:
            _, p = sleb(b, p)
        elif op == 0x42:
            _, p = sleb(b, p)
        elif op == 0x43:
            p += 4
        elif op == 0x44:
            p += 8
        elif op == 0x1c:
            n, p = uleb(b, p)
            p += n
        elif op == 0xd0:
            p += 1
        elif op == 0xfc:
            sub, p = uleb(b, p)
            op = (0xfc, sub)
            if sub <= 7:
                pass
            elif sub == 8:
                _, p = uleb(b, p); _, p = uleb(b, p)
            elif sub in (9, 11, 13, 15, 16, 17):
                _, p = uleb(b, p)
            elif sub in (10, 12, 14):
                _, p = uleb(b, p); _, p = uleb(b, p)
            else:
                raise SystemExit(f"outline-call: unknown 0xfc {sub} at {at:#x}")
        elif op == 0xfe:
            sub, p = uleb(b, p)
            op = (0xfe, sub)
            if sub == 3:
                p += 1
            else:
                p = memarg(b, p)
        elif op in (0x00, 0x01, 0x05, 0x0b, 0x0f, 0x1a, 0x1b) or 0x45 <= op <= 0xc4 or op == 0xd1:
            pass
        else:
            raise SystemExit(f"outline-call: unknown opcode {op:#x} at {at:#x}")
        yield at, op, imm, p

# ---- liveness ------------------------------------------------------------------

def liveness(code):
    """Per instruction, the locals live before it (code: list of (at, op, imm, next))."""
    n = len(code)
    match, else_at, stack = {}, {}, []
    for k, (_, op, _, _) in enumerate(code):
        if op in BLOCK or op == 0x03:
            stack.append(k)
        elif op == 0x05:
            else_at[stack[-1]] = k
        elif op == 0x0b:
            match[stack.pop() if stack else -1] = k
    succ, ctl = [], []
    for k, (_, op, imm, _) in enumerate(code):
        def target(d):
            if d >= len(ctl):
                return n
            kind, s = ctl[-1 - d]
            return s + 1 if kind == 0x03 else match[s] + 1
        nxt = [k + 1]
        if op in (0x02, 0x03):
            ctl.append((op, k))
        elif op == 0x04:
            ctl.append((op, k))
            nxt = [k + 1, else_at[k] + 1 if k in else_at else match[k]]
        elif op == 0x05:
            nxt = [match[ctl[-1][1]]]
        elif op == 0x0b:
            if ctl:
                ctl.pop()
            else:
                nxt = [n]
        elif op == 0x0c:
            nxt = [target(imm)]
        elif op == 0x0d:
            nxt = [k + 1, target(imm)]
        elif op == 0x0e:
            nxt = sorted({target(d) for d in imm})
        elif op == 0x0f:
            nxt = [n]
        elif op == 0x00:
            nxt = []
        succ.append([min(x, n) for x in nxt])
    use = [{imm} if op == 0x20 else set() for (_, op, imm, _) in code]
    dfn = [{imm} if op in (0x21, 0x22) else set() for (_, op, imm, _) in code]
    live = [set() for _ in range(n + 1)]
    changed = True
    while changed:
        changed = False
        for k in range(n - 1, -1, -1):
            out = set()
            for s in succ[k]:
                out |= live[s]
            new = (out - dfn[k]) | use[k]
            if new != live[k]:
                live[k] = new
                changed = True
    return live, succ, use, dfn

# ---- module ---------------------------------------------------------------------

def sections(b):
    if b[:8] != b"\0asm\1\0\0\0":
        raise SystemExit("outline-call: not a wasm module")
    p, out = 8, []
    while p < len(b):
        sid = b[p]
        size, q = uleb(b, p + 1)
        out.append([sid, q, q + size, p])
        p = q + size
    return out

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("output")
    ap.add_argument("--func", required=True)
    ap.add_argument("--start", required=True, type=lambda s: int(s, 0))
    ap.add_argument("--end", required=True, type=lambda s: int(s, 0))
    ap.add_argument("--params", required=True)
    ap.add_argument("--result", required=True, type=int)
    ap.add_argument("--name", required=True)
    a = ap.parse_args()
    params = [int(x) for x in a.params.split(",")]
    b = bytearray(open(a.input, "rb").read())
    secs = sections(b)
    by = {}
    for s in secs:
        if s[0] == 0:
            nlen, q = uleb(b, s[1])
            name = b[q:q + nlen].decode()
            by["name" if name == "name" else "custom:" + name] = s
        else:
            by[s[0]] = s

    # Imported functions shift the function index space.
    imported = 0
    _, p, end, _ = by[2]
    cnt, p = uleb(b, p)
    for _ in range(cnt):
        for _ in range(2):
            l, p = uleb(b, p); p += l
        kind = b[p]; p += 1
        if kind == 0:
            _, p = uleb(b, p); imported += 1
        elif kind == 1:
            p += 1; flags, p = uleb(b, p); _, p = uleb(b, p)
            if flags & 1: _, p = uleb(b, p)
        elif kind == 2:
            flags, p = uleb(b, p); _, p = uleb(b, p)
            if flags & 1: _, p = uleb(b, p)
        elif kind == 3:
            p += 2
        elif kind == 4:
            p += 1; _, p = uleb(b, p)

    # Function names: find FUNC, and make sure NAME is free.
    _, p, end, _ = by["name"]
    nlen, p = uleb(b, p); p += nlen
    fidx = None
    names_at = None
    while p < end:
        sub = b[p]; size, q = uleb(b, p + 1)
        if sub == 1:
            names_at = (p, q, q + size)
            c, r = uleb(b, q)
            for _ in range(c):
                i, r = uleb(b, r)
                l, r = uleb(b, r)
                nm = b[r:r + l].decode(); r += l
                if nm == a.func: fidx = i
                if nm == a.name: raise SystemExit(f"outline-call: {a.name} exists already")
        p = q + size
    if fidx is None:
        raise SystemExit(f"outline-call: no function {a.func}")
    local_func = fidx - imported

    # Types: the function's, for its locals' types, and the new one's.
    _, p, end, _ = by[1]
    tcnt, p = uleb(b, p)
    types = []
    for _ in range(tcnt):
        if b[p] != 0x60: raise SystemExit("outline-call: unexpected type form")
        p += 1
        np_, p = uleb(b, p); ps = bytes(b[p:p + np_]); p += np_
        nr, p = uleb(b, p); rs = bytes(b[p:p + nr]); p += nr
        types.append((ps, rs))
    _, p, fend, _ = by[3]
    fcnt, p = uleb(b, p)
    ftypes = []
    for _ in range(fcnt):
        t, p = uleb(b, p); ftypes.append(t)
    fparams = types[ftypes[local_func]][0]

    # The function's body.
    _, p, cend, _ = by[10]
    ccnt, p = uleb(b, p)
    for _ in range(local_func):
        size, p = uleb(b, p); p += size
    body_at = p
    size, p = uleb(b, p)
    body_end = p + size
    ldecl_at = p
    ld, p = uleb(b, p)
    ltypes = list(fparams)
    for _ in range(ld):
        c, p = uleb(b, p); ltypes += [b[p]] * c; p += 1
    code_at = p
    if not (code_at <= a.start < a.end <= body_end):
        raise SystemExit("outline-call: the stretch is not in the function's code")

    code = list(decode(b, code_at, body_end))
    at = {c[0]: k for k, c in enumerate(code)}
    if a.start not in at or a.end not in at:
        raise SystemExit("outline-call: START and END must be instruction boundaries")
    s, e = at[a.start], at[a.end]
    live, succ, use, dfn = liveness(code)

    # One stretch: every edge from inside stays inside or falls out at its end.
    depth = 0
    for k in range(s, e):
        op = code[k][1]
        if op in BLOCK: depth += 1
        elif op == 0x0b: depth -= 1
        if depth < 0: raise SystemExit("outline-call: the stretch ends a block it did not open")
        for t in succ[k]:
            # Inside, or falling through its last instruction to END.
            if not (s <= t < e or t == e and k == e - 1 and code[k][1] not in (0x0c, 0x0d, 0x0e)):
                raise SystemExit(f"outline-call: a branch at {code[k][0]:#x} leaves the stretch")
    if depth != 0:
        raise SystemExit("outline-call: the stretch leaves a block open")
    written = set()
    for k in range(s, e): written |= dfn[k]
    outs = written & live[e]
    if outs != {a.result}:
        raise SystemExit(f"outline-call: locals set in the stretch and read after it: {sorted(outs)}")
    # Liveness inside the stretch alone: what it reads before setting.
    inner = [set() for _ in range(e - s + 1)]
    changed = True
    while changed:
        changed = False
        for k in range(e - 1, s - 1, -1):
            out = set()
            for t in succ[k]:
                if s <= t < e: out |= inner[t - s]
            new = (out - dfn[k]) | use[k]
            if new != inner[k - s]:
                inner[k - s] = new; changed = True
    ins = inner[0]
    if not ins <= set(params):
        raise SystemExit(f"outline-call: the stretch reads locals set before it: {sorted(ins - set(params))}")

    # The new function: PARAMS, then every local of FUNC (k -> k + len(params)), so the stretch's
    # code keeps its shape; the parameters' old locals map to the parameters.
    np_ = len(params)
    def remap(k):
        return params.index(k) if k in params else k + np_
    rtype = ltypes[a.result]
    ptypes = bytes(ltypes[k] for k in params)
    try:
        tnew = types.index((ptypes, bytes([rtype])))
        type_bytes = None
    except ValueError:
        tnew = len(types)
        type_bytes = b"\x60" + enc_u(np_) + ptypes + b"\x01" + bytes([rtype])
    newcode = bytearray()
    for k in range(s, e):
        o, op, imm, nx = code[k]
        if op in (0x20, 0x21, 0x22):
            newcode.append(op); newcode += enc_u(remap(imm))
        else:
            newcode += b[o:nx]
    newcode += b"\x20" + enc_u(remap(a.result)) + b"\x0b"
    groups = []
    for t in ltypes:
        if groups and groups[-1][1] == t: groups[-1][0] += 1
        else: groups.append([1, t])
    decl = enc_u(len(groups)) + b"".join(enc_u(c) + bytes([t]) for c, t in groups)
    newbody = decl + newcode
    newfunc = imported + fcnt
    call = bytearray()
    for k in params: call += b"\x20" + enc_u(k)
    call += b"\x10" + enc_u(newfunc) + b"\x21" + enc_u(a.result)
    oldbody = b[ldecl_at:a.start] + call + b[a.end:body_end]

    # Write the module again, section by section.
    out = bytearray(b[:8])
    def sec(sid, payload):
        out.append(sid); out.extend(enc_u(len(payload))); out.extend(payload)
    for sid, ps, pe, hdr in secs:
        if sid == 1 and type_bytes is not None:
            sec(1, enc_u(tcnt + 1) + b[ps + len(enc_u(tcnt)):pe] + type_bytes)
        elif sid == 3:
            sec(3, enc_u(fcnt + 1) + b[ps + len(enc_u(fcnt)):pe] + enc_u(tnew))
        elif sid == 10:
            head = enc_u(ccnt + 1) + b[ps + len(enc_u(ccnt)):body_at]
            tail = b[body_end:pe]
            sec(10, head + enc_u(len(oldbody)) + oldbody + tail + enc_u(len(newbody)) + newbody)
        elif sid == 0 and (sid, ps, pe, hdr) == tuple(by["name"]):
            np0, q = uleb(b, ps)
            payload = bytearray(b[ps:q + np0])
            r = q + np0
            while r < pe:
                sub = b[r]; size, q2 = uleb(b, r + 1)
                body = b[q2:q2 + size]
                if sub == 1:
                    c, z = uleb(body, 0)
                    body = enc_u(c + 1) + body[z:] + enc_u(newfunc) + enc_name(a.name)
                payload.append(sub); payload += enc_u(len(body)) + body
                r = q2 + size
            sec(0, bytes(payload))
        else:
            out.extend(b[hdr:pe])
    open(a.output, "wb").write(out)
    print(f"outline-call: {a.func}[{a.start:#x}, {a.end:#x}) -> {a.name} (function {newfunc}, {len(newcode)} bytes)", file=sys.stderr)

main()
