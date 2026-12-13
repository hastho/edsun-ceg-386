#!/usr/bin/env python3
"""SPTEST.PY -- the CEGSPELL checks in Python, for comparing with SPTEST.PAS.

  python3 SPTEST.PY dictionary.DCT words.txt

Reads an OpenSpellGEOS OLX1 dictionary and prints, for each word of the
list, K or U and the suggestions, in the order CEGSPELL gives them."""
import struct, sys

def load(fn):
    d = open(fn, 'rb').read()
    assert d[:4] == b'OLX1' and d[4] == 1
    nrec, B = struct.unpack('<II', d[12:20])
    lo = struct.unpack('<I', d[24:28])[0]
    idx = [d[64 + 65*i + 1:64 + 65*i + 1 + d[64 + 65*i]] for i in range(B)]
    leaves = []
    for i in range(B):
        L = d[lo + 1024*i:lo + 1024*(i + 1)]
        cnt = struct.unpack('<H', L[2:4])[0]
        p, key, recs = 4, b'', []
        for _ in range(cnt):
            sp, sl = L[p], L[p + 1]
            vl = struct.unpack('<H', L[p + 2:p + 4])[0]
            key = key[:sp] + L[p + 4:p + 4 + sl]
            recs.append((key.decode('latin1'), L[p + 4 + sl] if vl else 0))
            p += 4 + sl + (vl if vl <= 96 else 4)
        leaves.append(recs)
    lang = d[36:44].rstrip(b'\0').decode()
    return lang, nrec, idx, leaves

lang, nrec, idx, leaves = load(sys.argv[1])
idxs = [k.decode('latin1') for k in idx]
words = {}
for recs in leaves:
    for k, v in recs:
        if v: words[k] = v

def find_leaf(k):
    if k < idxs[0]: return -1
    lo, hi = 0, len(idxs) - 1
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if idxs[mid] <= k: lo = mid
        else: hi = mid - 1
    return lo

def lookup(k):
    if not 0 < len(k) <= 64: return 0
    return words.get(k, 0)

def lower(s): return ''.join(chr(ord(c) + 32) if 'A' <= c <= 'Z' else c for c in s)
def title(s):
    s = lower(s)
    return s[:1].upper() + s[1:] if s[:1].isalpha() and 'a' <= s[0] <= 'z' else s
def has_upper(s): return any('A' <= c <= 'Z' for c in s)
def is_title(s): return len(s) > 0 and 'A' <= s[0] <= 'Z' and not has_upper(s[1:])
def is_caps(s): return has_upper(s) and not any('a' <= c <= 'z' for c in s)

def known(w):
    if lookup(w) > 0: return True
    if is_title(w) or is_caps(w):
        if lookup(lower(w)) == 1: return True
    if is_caps(w) and len(w) > 1:
        if lookup(title(w)) > 0: return True
    return False

def dist(a, b):
    if abs(len(a) - len(b)) > 2: return 3
    p1 = list(range(len(b) + 1)); p2 = p1[:]
    for i in range(1, len(a) + 1):
        c0 = [i] + [0]*len(b); m = i
        for j in range(1, len(b) + 1):
            c = 0 if a[i-1] == b[j-1] else 1
            v = min(p1[j-1] + c, p1[j] + 1, c0[j-1] + 1)
            if i > 1 and j > 1 and a[i-1] == b[j-2] and a[i-2] == b[j-1]:
                v = min(v, p2[j-2] + 1)
            v = min(v, 3); c0[j] = v; m = min(m, v)
        p2, p1 = p1, c0
        if m >= 3: return 3
    return p1[len(b)]

ALPHA = "abcdefghijklmnopqrstuvwxyz'"
VOWELS = 'aeiouy'
NEAR = ['qwszy', 'vghn', 'xdfv', 'serfcx', 'wrsd', 'drtgvc', 'ftyhbvz',
        'gyujnbz', 'uokj', 'huikmn', 'jiolm', 'kop', 'njk', 'bhjm', 'ipkl',
        'ol', 'wa', 'etdf', 'awedxzy', 'ryfgz', 'yijhz', 'cfgb', 'qeas',
        'zsdcy', 'tughasx', 'asxtugh']
def suggest(w):
    out = []
    def offer(s):
        if len(out) < 8 and s not in out: out.append(s)
    caps = 'A' <= w[0] <= 'Z'
    def probe(v):
        if len(out) >= 8: return
        f = lookup(v)
        if f == 1: offer(title(v) if caps else v)
        elif f == 2: offer(v)
        elif caps:
            t = title(v)
            if lookup(t) > 0: offer(t)
    b = lower(w); n = len(b)
    t = title(b)
    if t != w and lookup(t) == 2: offer(t)
    u = b.upper()
    if u != w and lookup(u) > 0: offer(u)
    for i in range(n - 1):
        if b[i] != b[i+1]: probe(b[:i] + b[i+1] + b[i] + b[i+2:])
    for i in range(n - 1):
        if b[i] == b[i+1]: probe(b[:i] + b[i+1:])
    for i in range(n):
        if i == n - 1 or b[i] != b[i+1]: probe(b[:i] + b[i] + b[i:])
    for i in range(n):
        if b[i] in VOWELS:
            for c in VOWELS:
                if c != b[i]: probe(b[:i] + c + b[i+1:])
    for i in range(n):
        if 'a' <= b[i] <= 'z':
            for c in NEAR[ord(b[i]) - 97]: probe(b[:i] + c + b[i+1:])
    for i in range(n + 1):
        for c in ALPHA: probe(b[:i] + c + b[i:])
    for i in range(1, n - 1):
        if (3 <= i <= n - 3) or (i == 1 and b[0] == 'a'):
            v, k = b[:i], b[i:]
            if len(out) < 8 and lookup(v) == 1 and lookup(k) == 1:
                offer((title(v) if caps else v) + ' ' + k)
    for i in range(n):
        if i == 0 or b[i] != b[i-1]: probe(b[:i] + b[i+1:])
    for i in range(n):
        for c in ALPHA:
            if c != b[i]: probe(b[:i] + c + b[i+1:])
    l0 = max(find_leaf(b), 0)
    for pas in (1, 2):
        for li in (l0 - 1, l0, l0 + 1):
            if 0 <= li < len(leaves) and len(out) < 8:
                for k, v in leaves[li]:
                    if v and dist(b, lower(k)) == pas:
                        offer(title(k) if v == 1 and caps else k)
    return out

print(f'{lang} {nrec} words, {len(idx)} leaves')
for line in open(sys.argv[2]):
    s = line.rstrip()
    if not s: continue
    if known(s): print(s, 'K')
    else: print(s, 'U' + ''.join(f' [{x}]' for x in suggest(s)))
