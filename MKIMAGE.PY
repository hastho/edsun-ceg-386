#!/usr/bin/env python3
"""MKIMAGE.PY -- render the greyscale sample image SPHERES.PGM for CEGWRITE.

Three shaded spheres on a checkerboard floor under a sky gradient,
320x200, 8-bit greyscale, binary PGM (P5).  Ray traced here, so the
image carries no third-party rights.  Smooth gradients (sky, sphere
shading, soft shadows) are what CEG blends render without banding.

Usage:  python3 MKIMAGE.PY      -> SPHERES.PGM
        python3 MKIMAGE.PY BIG  -> also BIG.PGM, the same scaled to
                                   1024x800 (TSTWRITE.BAT's too-large
                                   image test)
"""
import sys
import numpy as np

W, H = 320, 200
SPHERES = [  # centre x, y, z, radius, albedo
    (-1.25, 0.75, 5.2, 0.75, 0.85),
    (0.35, 1.0, 6.4, 1.0, 0.55),
    (1.55, 0.5, 4.6, 0.5, 0.95),
]
LIGHT = np.array([-0.5, 0.8, -0.35])
LIGHT /= np.linalg.norm(LIGHT)


def trace(o, d):
    """nearest hit: (t, normal, albedo) or None; floor is y = 0"""
    best = None
    for cx, cy, cz, r, alb in SPHERES:
        c = np.array([cx, cy, cz])
        oc = o - c
        b = np.dot(oc, d)
        q = np.dot(oc, oc) - r * r
        disc = b * b - q
        if disc > 0:
            t = -b - np.sqrt(disc)
            if t > 1e-4 and (best is None or t < best[0]):
                p = o + t * d
                best = (t, (p - c) / r, alb)
    if d[1] < 0:
        t = -o[1] / d[1]
        if t > 1e-4 and (best is None or t < best[0]):
            p = o + t * d
            chk = (int(np.floor(p[0])) + int(np.floor(p[2]))) & 1
            best = (t, np.array([0.0, 1.0, 0.0]), 0.75 if chk else 0.3)
    return best


def shade(o, d, depth=0):
    hit = trace(o, d)
    if hit is None:  # sky: lighter towards the horizon
        return 0.95 - 0.55 * max(d[1], 0.0) ** 0.6
    t, n, alb = hit
    p = o + t * d
    # soft shadow: average a few rays towards a small area light
    lit = 0.0
    for jx in (-0.06, 0.0, 0.06):
        for jz in (-0.06, 0.0, 0.06):
            ld = LIGHT + np.array([jx, 0.0, jz])
            ld /= np.linalg.norm(ld)
            if trace(p + n * 1e-3, ld) is None:
                lit += max(np.dot(n, ld), 0.0)
    lit /= 9.0
    col = alb * (0.18 + 0.82 * lit)
    if depth == 0 and n[1] < 0.999:  # spheres: a little reflection
        r = d - 2 * np.dot(d, n) * n
        col = 0.8 * col + 0.2 * shade(p + n * 1e-3, r, 1)
    # fog towards the horizon
    f = np.exp(-t * 0.035)
    return col * f + 0.9 * (1 - f)


def main():
    img = np.zeros((H, W))
    o = np.array([0.0, 1.3, 0.0])
    for y in range(H):
        for x in range(W):
            acc = 0.0
            for sx, sy in ((0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)):
                u = (x + sx - W / 2) / H * 1.1
                v = -(y + sy - H / 2) / H * 1.1
                d = np.array([u, v - 0.12, 1.0])
                acc += shade(o, d / np.linalg.norm(d))
            img[y, x] = acc / 4
    g = np.clip(img, 0, 1) ** (1 / 1.6) * 255
    with open("SPHERES.PGM", "wb") as f:
        f.write(b"P5\n# CEGWRITE sample, ray traced by MKIMAGE.PY\n%d %d\n255\n" % (W, H))
        f.write(np.round(g).astype(np.uint8).tobytes())
    print("SPHERES.PGM", W, H)
    if sys.argv[1:] == ["BIG"]:
        bw, bh = 1024, 800
        ys = np.minimum(np.arange(bh) * H // bh, H - 1)
        xs = np.minimum(np.arange(bw) * W // bw, W - 1)
        big = np.round(g).astype(np.uint8)[ys][:, xs]
        with open("BIG.PGM", "wb") as f:
            f.write(b"P5\n%d %d\n255\n" % (bw, bh))
            f.write(big.tobytes())
        print("BIG.PGM", bw, bh)


main()
