#!/usr/bin/env python3
"""MKBIG.PY -- a long test document for CEGWRITE's document window.

  python3 MKBIG.PY [KB] > BIG.MD

Writes about KB kilobytes (default 200) of Markdown: numbered
paragraphs of plain words with bold, italic and coloured runs, headings,
code fences and three images (SPHERES.PGM).  The words are a fixed list
and the order is pseudo-random with a fixed seed, so the file is the
same every time."""
import random, sys

WORDS = """the a of and to in is it that was for on are as with his they at be
this from have or by one had not but what all were when we there can an
your which their said if do will each about how up out them then she many
some so these would other into has more her two like him see time could no
make than first been its who now people my made over did down only way find
use may water long little very after words called just where most know get
through back much before go good new write our used me man too any day same
right look think also around another came come work three word must because
does part even place well such here take why things help put years different
away again off went old number great tell men say small every found still
between name should home big give air line set own under read last never us
left end along while might next sound below saw something thought both few
those always looked show large often together asked house world going want
school important until form food keep children feet land side without boy
once animals life enough took sometimes four head above kind began almost
live page got earth need far hand high year mother light parts country father
let night following picture being study second eyes soon times story boys
since white days ever paper hard near sentence better best across during
today others however sure means knew try told young miles sun ways thing
whole hear example heard several change answer room sea against top turned
learn point city play toward five using himself usually money seen car
morning""".split()
COLS = ['#a80000', '#0000a8', '#00a800', '#a800a8']   # CEGWRITE's palette

def sentence(r):
    n = r.randint(6, 16)
    w = [r.choice(WORDS) for _ in range(n)]
    w[0] = w[0].capitalize()
    return ' '.join(w) + r.choice(['.', '.', '.', '?', '!'])

def styled(r, s):
    w = s.split(' ')
    if len(w) > 4 and r.random() < 0.5:
        i = r.randint(1, len(w) - 3)
        k = r.choice(['**', '*', '***', 'col'])
        if k == 'col':
            w[i] = '<span style="color:%s">%s</span>' % (r.choice(COLS), w[i])
        else:
            w[i] = k + w[i] + k
    return ' '.join(w)

def main():
    kb = int(sys.argv[1]) if len(sys.argv) > 1 else 200
    r = random.Random(1991)
    out, size, n, ch, img = [], 0, 0, 0, 0
    while size < kb * 1024:
        if n % 40 == 0:
            ch += 1
            out.append('# Chapter %d\n' % ch)
        elif n % 13 == 0:
            out.append('## Section %d.%d\n' % (ch, n % 40))
        if n % 397 == 50 and img < 3:
            img += 1
            out.append('![](SPHERES.PGM)\n')
        if n % 31 == 7:
            out.append('```\n' + '\n'.join('  line %d of the listing' % i
                                          for i in range(r.randint(2, 6))) +
                       '\n```\n')
        n += 1
        text = 'Paragraph %d. ' % n + ' '.join(
            styled(r, sentence(r)) for _ in range(r.randint(1, 6)))
        out.append(text + '\n')
        size = sum(len(x) + 1 for x in out)
    # CR LF, as CEGWRITE writes it
    sys.stdout.buffer.write(('\n'.join(out).rstrip('\n') + '\n').replace('\n', '\r\n')
                           .encode('ascii'))

main()
