"""Draws the backgrounds of the iPhone app: python3 scripts/draw-phone-scenes.py StreamNitPhone/Scenes (needs playwright)."""
import math, random, sys
from playwright.sync_api import sync_playwright


def ridge(W, H, base, amp, seed, rough=.55, steps=8):
    """Midpoint displacement ridge as a closed path."""
    r = random.Random(seed); p = [r.uniform(-.3, .3), r.uniform(-.3, .3)]; a = 1.0
    for _ in range(steps):
        q = []
        for u, v in zip(p, p[1:]): q += [u, (u + v) / 2 + r.uniform(-a, a) * .5]
        p = q + [p[-1]]; a *= rough
    n = len(p) - 1
    return 'M0 %d' % H + ''.join(f'L{i * W / n:.1f} {H * base - v * H * amp:.1f}' for i, v in enumerate(p)) + f'L{W} {H}Z'


def lin(i, *stops, x2=0, y2=1):
    return f'<linearGradient id="{i}" x1="0" y1="0" x2="{x2}" y2="{y2}">' + ''.join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a}"/>' for o, c, a in [(s + (1,))[:3] for s in stops]) + '</linearGradient>'


def rad(i, c, a=1, mid=.4):
    return f'<radialGradient id="{i}"><stop offset="0" stop-color="{c}" stop-opacity="{a}"/><stop offset="{mid}" stop-color="{c}" stop-opacity="{a * .35}"/><stop offset="1" stop-color="{c}" stop-opacity="0"/></radialGradient>'


def stars(W, H, n, seed, top=.6):
    r = random.Random(seed)
    return ''.join(f'<circle cx="{r.random() * W:.0f}" cy="{r.random() ** 1.3 * H * top:.0f}" r="{r.choice([.8, 1, 1.3, 2.2]) * H / 900:.1f}" fill="#fff" opacity="{r.uniform(.25, .95):.2f}"/>' for _ in range(n))


def pines(W, H, base, size, seed, fill, gap=.5, free=(2, 2)):
    r = random.Random(seed); o = ''; x = -size
    while x < W + size:
        s = size * r.uniform(.6, 1.25); y = H * base + r.uniform(-.02, .03) * H; w = s * .36; d = f'M{x:.0f} {y - s:.0f}'
        L = []; R = []
        for k in range(1, 6):
            yy = y - s + s * k / 5; ww = w * (k / 5) ** .85
            L += [f'L{x - ww:.0f} {yy:.0f}', f'L{x - ww * .55:.0f} {yy - s * .03:.0f}']; R += [f'L{x + ww:.0f} {yy:.0f}', f'L{x + ww * .55:.0f} {yy - s * .03:.0f}']
        if not free[0] < x / W < free[1]: o += d + ''.join(R[:-1]) + f'L{x:.0f} {y:.0f}' + ''.join(reversed(L[:-1])) + 'Z'
        x += s * gap * r.uniform(.6, 1.2)
    return f'<path d="{o}" fill="{fill}"/><rect y="{H * base - 2:.0f}" width="{W}" height="{H}" fill="{fill}"/>'


def aurora(W, H):
    o = f'<defs>{lin("s", (0, "#071a33"), (.55, "#0f4a5c"), (1, "#2a7f7a"))}{rad("m", "#d9fff2", .9)}{lin("au", (0, "#7cffcb", 0), (.6, "#5df2b8", .75), (1, "#b48bff", 0))}{lin("au2", (0, "#a98bff", 0), (.6, "#8f7bff", .7), (1, "#5df2b8", 0))}<filter id="b"><feGaussianBlur stdDeviation="{H * .013}"/></filter></defs><rect width="{W}" height="{H}" fill="url(#s)"/>' + stars(W, H, 170, 4)
    def curtain(y, h, ph, fill):
        t = [(x / 60 * W, H * (y + .07 * math.sin(x / 60 * 7 + ph) + .03 * math.sin(x / 60 * 17 + ph))) for x in range(-6, 67)]
        return f'<path d="M' + 'L'.join(f'{a:.0f} {b:.0f}' for a, b in t) + 'L' + 'L'.join(f'{a:.0f} {b - H * h * (1 + .3 * math.sin(a / W * 23 + ph)):.0f}' for a, b in reversed(t)) + f'Z" fill="url(#{fill})" filter="url(#b)"/>'
    o += curtain(.30, .30, 2.2, 'au2') + curtain(.52, .30, .4, 'au')
    o += f'<path d="{ridge(W, H, .60, .26, 21)}" fill="#1b5a66"/><path d="{ridge(W, H, .70, .22, 8)}" fill="#0f3b4b"/>'
    return o + pines(W, H, .86, H * .16, 3, '#06212e') + pines(W, H, .99, H * .27, 9, '#030f18', .62)


def ferry(W, H):
    cx, cy = W * .64, H * .47; R = H * .15
    o = f'<defs>{lin("s", (0, "#2b1650"), (.35, "#8a2f6b"), (.62, "#f0675a"), (.8, "#ffb56b"))}{lin("w", (0, "#d8584f"), (.35, "#7a2b63"), (1, "#1e1140"))}{rad("g", "#ffd28a", .95)}{lin("sun", (0, "#fff3c4"), (1, "#ff9a5a"))}</defs><rect width="{W}" height="{H}" fill="url(#s)"/>'
    o += f'<circle cx="{cx}" cy="{cy}" r="{H * .6}" fill="url(#g)"/><circle cx="{cx}" cy="{cy}" r="{R}" fill="url(#sun)"/>'
    r = random.Random(5)
    for i in range(9):
        y = H * r.uniform(.08, .5); w = W * r.uniform(.12, .4); o += f'<ellipse cx="{r.random() * W:.0f}" cy="{y:.0f}" rx="{w:.0f}" ry="{H * r.uniform(.006, .02):.0f}" fill="#ffd9b0" opacity="{r.uniform(.12, .4):.2f}"/>'
    hz = H * .56; o += f'<path d="{ridge(W, H, .555, .07, 17)}" fill="#6b2a63"/><rect y="{hz}" width="{W}" height="{H}" fill="url(#w)"/>'
    for i in range(46):
        y = hz + (i / 46) ** 1.5 * H * .44 + 3; k = (y - hz) / H; w = R * (.5 + 2.2 * k) * r.uniform(.5, 1.2)
        o += f'<rect x="{cx - w + r.uniform(-1, 1) * R * k * 2:.0f}" y="{y:.0f}" width="{2 * w:.0f}" height="{2 + k * 16:.0f}" rx="4" fill="#ffd28a" opacity="{.75 - k * 1.1:.2f}"/>'
    s = H / 900; x, y = W * .36, hz + 46 * s
    return o + (f'<g transform="translate({x} {y}) scale({s * 1.25})" fill="#180c2e"><path d="M-190 0H190L160 44H-165Z"/><rect x="-140" y="-34" width="250" height="36"/><rect x="-100" y="-64" width="150" height="32"/><rect x="-20" y="-104" width="30" height="42"/>'
                + ''.join(f'<rect x="{-126 + k * 27}" y="-24" width="15" height="13" fill="#ffd98f"/>' for k in range(9)) + '</g>')


def neon(W, H):
    r = random.Random(12)
    o = f'<defs>{lin("s", (0, "#12062e"), (.5, "#4a1070"), (.8, "#e0348a"))}{rad("g", "#ff4fa3", .8)}{rad("g2", "#38e0ff", .7)}{lin("st", (0, "#2b0d4a"), (1, "#07030f"))}</defs><rect width="{W}" height="{H}" fill="url(#s)"/><circle cx="{W * .6}" cy="{H * .62}" r="{H * .62}" fill="url(#g)"/><circle cx="{W * .15}" cy="{H * .5}" r="{H * .4}" fill="url(#g2)"/>'
    for layer, (c, lo, hi, wn) in enumerate((('#5a1b85', .32, .62, .10), ('#351059', .22, .55, .28), ('#15062b', .12, .46, .55))):
        x = -20
        while x < W:
            w = H * r.uniform(.07, .15) * (1 + layer * .25); h = H * r.uniform(lo, hi) * (1.05 if layer < 2 else 1); y = H * .8 - h; o += f'<rect x="{x:.0f}" y="{y:.0f}" width="{w + 1:.0f}" height="{h + 4:.0f}" fill="{c}"/>'
            if layer:
                g = H * .021
                for a in range(int(w / g) - 1):
                    for b in range(int(h / g / 1.4) - 1):
                        if r.random() < wn * .55: o += f'<rect x="{x + g * (a + .7):.0f}" y="{y + g * 1.4 * (b + .8):.0f}" width="{g * .5:.0f}" height="{g * .7:.0f}" fill="{r.choice(["#ffd36b", "#ff7ac0", "#6be8ff", "#fff0c9"])}" opacity="{r.uniform(.5, 1):.2f}"/>'
                if r.random() < .4: o += f'<rect x="{x + w * .15:.0f}" y="{y + h * .12:.0f}" width="{w * .12:.0f}" height="{h * .4:.0f}" rx="4" fill="{r.choice(["#ff4fa3", "#38e0ff", "#ffe05c"])}"/>'
            x += w + (r.uniform(0, H * .05) if layer == 2 else 0)
    o += f'<rect y="{H * .8}" width="{W}" height="{H}" fill="url(#st)"/>'
    for i in range(70):
        x = r.random() * W; y = H * r.uniform(.8, 1); o += f'<rect x="{x:.0f}" y="{y:.0f}" width="{r.uniform(20, 130) * H / 900:.0f}" height="{r.uniform(2, 6) * H / 900:.0f}" rx="2" fill="{r.choice(["#ff4fa3", "#38e0ff", "#ffd36b"])}" opacity="{r.uniform(.15, .6):.2f}"/>'
    s = H / 900; x = W * .5
    o += f'<g transform="translate({x} {H * .93}) scale({s})" fill="#05020c"><path d="M-9 0V-95C-34 -92 -34 -160 -2 -166A19 19 0 1 1 10 -166C38 -160 38 -92 15 -95V0Z"/><path d="M-92 -196Q3 -290 98 -196Q74 -212 50 -196Q26 -212 3 -196Q-22 -212 -45 -196Q-70 -212 -92 -196Z" fill="#ff4fa3"/><rect x="1" y="-246" width="4" height="130"/></g>'
    for i in range(130):
        x = r.random() * W; y = r.random() * H; o += f'<path d="M{x:.0f} {y:.0f}l{-7 * s:.0f} {40 * s:.0f}" stroke="#cfe9ff" stroke-width="{1.4 * s:.1f}" opacity=".22"/>'
    return o


def dunes(W, H):
    o = f'<defs>{lin("s", (0, "#ff7d3c"), (.45, "#ffb45e"), (.75, "#ffe0a0"))}{rad("g", "#fff3cf", .9)}{lin("d1", (0, "#e8843c"), (1, "#b4482a"))}{lin("d2", (0, "#c4512c"), (1, "#6f2030"))}{lin("d3", (0, "#7d2636"), (1, "#2c0d22"))}</defs><rect width="{W}" height="{H}" fill="url(#s)"/><circle cx="{W * .66}" cy="{H * .32}" r="{H * .5}" fill="url(#g)"/><circle cx="{W * .66}" cy="{H * .32}" r="{H * .135}" fill="#fff6dc"/><circle cx="{W * .80}" cy="{H * .19}" r="{H * .045}" fill="#ffe9c0"/>'
    o += f'<path d="{ridge(W, H, .60, .10, 31, .5)}" fill="#f09a55"/>'
    P = lambda *a: ' '.join(f'{W * a[i]:.0f} {H * a[i + 1]:.0f}' for i in range(0, len(a), 2))
    o += f'<path d="M0 {H * .7}C{P(.2, .52, .35, .6, .5, .68)}C{P(.65, .76, .8, .56, 1, .64)}V{H}H0Z" fill="url(#d1)"/><path d="M0 {H * .78}C{P(.15, .72, .3, .66, .46, .8)}C{P(.6, .9, .8, .74, 1, .82)}V{H}H0Z" fill="url(#d2)"/><path d="M{P(.30, .715)}C{P(.36, .72, .42, .77, .46, .8)}C{P(.5, .86, .4, .95, .36, 1)}H0V{H * .9}C{P(.12, .84, .22, .76, .30, .715)}Z" fill="#8c2f34" opacity=".55"/><path d="M0 {H * .95}C{P(.3, .82, .6, .98, 1, .88)}V{H}H0Z" fill="url(#d3)"/>'
    s = H / 900
    for k in range(4):
        x = W * (.55 + .045 * k); y = H * (.843 - .002 * k); o += f'<g transform="translate({x:.0f} {y:.0f}) scale({s * .62:.2f})" fill="#2c0d22"><path d="M-46 0V-52Q-44 -78 -22 -76Q-8 -110 8 -76Q30 -84 34 -66L52 -98Q58 -108 74 -102L78 -92L64 -90L48 -52Q46 -46 38 -44V0H30V-40H-30V0Z"/></g>'
    return o


def fog(W, H):
    o = f'<defs>{lin("s", (0, "#a9d6cf"), (.5, "#e4efe0"), (1, "#7fb3a8"))}{rad("g", "#fffbe6", 1)}{lin("f", (0, "#e4efe0", 0), (1, "#e4efe0", .8))}</defs><rect width="{W}" height="{H}" fill="url(#s)"/><circle cx="{W * .58}" cy="{H * .3}" r="{H * .45}" fill="url(#g)"/><path d="{ridge(W, H, .42, .22, 40)}" fill="#9cc7bd"/><rect y="{H * .3}" width="{W}" height="{H * .3}" fill="url(#f)"/>'
    for b, s, c, sd in ((.58, .15, '#79ac9f', 1), (.72, .23, '#478475', 2), (.86, .32, '#225a50', 3), (1.02, .46, '#0b302e', 5)):
        o += pines(W, H, b, H * s, sd, c, .55) + f'<rect y="{H * (b - .1)}" width="{W}" height="{H * .13}" fill="url(#f)" opacity="{.75 if b < .8 else .15}"/>'
    s = H / 900
    return o + f'<g fill="none" stroke="#1d4b45" stroke-width="{4 * s}" stroke-linecap="round">' + ''.join(f'<path d="M{W * x - 16 * s:.0f} {H * y - 8 * s:.0f}q{8 * s:.0f} {-8 * s:.0f} {16 * s:.0f} {8 * s:.0f}q{8 * s:.0f} {-16 * s:.0f} {16 * s:.0f} {-8 * s:.0f}"/>' for x, y in ((.44, .2), (.48, .16), (.52, .22), (.4, .26))) + '</g>'


def ring(W, H):
    cx, cy, R = W * .62, H * .42, H * .25
    o = f'<defs>{lin("s", (0, "#070a24"), (1, "#24125a"))}{rad("g", "#6f7bff", .7)}{rad("n", "#e05cff", .45)}{lin("p", (0, "#ffd7a1"), (.35, "#ff8f8a"), (.7, "#a64ad0"), (1, "#3a1f8a"), x2=.5)}<clipPath id="c"><circle cx="{cx}" cy="{cy}" r="{R}"/></clipPath>{rad("sh", "#070a24", 0)}</defs><rect width="{W}" height="{H}" fill="url(#s)"/><circle cx="{W * .2}" cy="{H * .75}" r="{H * .6}" fill="url(#n)"/><circle cx="{cx}" cy="{cy}" r="{H * .6}" fill="url(#g)"/>' + stars(W, H, 260, 7, 1)
    rg = lambda k: ''.join(f'<ellipse cx="{cx}" cy="{cy}" rx="{R * a}" ry="{R * a * .24}" fill="none" stroke="{c}" stroke-width="{H * w}" opacity="{q}"/>' for a, c, w, q in ((1.45, '#ffd9b0', .02, .8), (1.68, '#c79bff', .03, .75), (1.95, '#8f9bff', .012, .7)))
    bands = ''.join(f'<rect x="{cx - R}" y="{cy - R + R * 2 * y:.0f}" width="{2 * R}" height="{R * h:.0f}" fill="#fff" opacity="{a}"/>' for y, h, a in ((.18, .1, .16), (.36, .06, .2), (.52, .16, .1), (.76, .08, .1)))
    o += f'<g transform="rotate(-16 {cx} {cy})">{rg(0)}<circle cx="{cx}" cy="{cy}" r="{R}" fill="url(#p)"/><g clip-path="url(#c)">{bands}<circle cx="{cx - R * .5}" cy="{cy - R * .35}" r="{R * 1.35}" fill="none" stroke="#0a0a2a" stroke-width="{R * .7}" opacity=".35"/></g><clipPath id="h"><rect x="0" y="{cy}" width="{W * 1.4}" height="{H}"/></clipPath><g clip-path="url(#h)">{rg(1)}</g></g>'
    o += f'<circle cx="{W * .88}" cy="{H * .68}" r="{H * .035}" fill="#cfd4ff"/><path d="{ridge(W, H, .88, .1, 77, .62)}" fill="#120a33"/>'
    s = H / 900
    return o + f'<g transform="translate({W * .42} {H * .87}) scale({s * 1.1})"><path d="M-14 0V-50Q-14 -62 0 -62Q14 -62 14 -50V0Z" fill="#e8e6ff"/><circle cy="-74" r="17" fill="#e8e6ff"/><rect x="-11" y="-82" width="22" height="13" rx="6" fill="#ff8f8a"/></g>'


def cabin(W, H):
    o = f'<defs>{lin("s", (0, "#0d1b48"), (.6, "#3b4f9a"), (1, "#a7b4ea"))}{rad("m", "#fff6d9", .8)}{rad("l", "#ffb84d", .95)}{lin("sn", (0, "#e9edff"), (1, "#8f9bd6"))}</defs><rect width="{W}" height="{H}" fill="url(#s)"/>' + stars(W, H, 130, 9) + f'<circle cx="{W * .84}" cy="{H * .24}" r="{H * .28}" fill="url(#m)"/><circle cx="{W * .84}" cy="{H * .24}" r="{H * .065}" fill="#fff6d9"/><path d="{ridge(W, H, .56, .3, 14)}" fill="#5a6cb8"/>' + pines(W, H, .72, H * .24, 6, '#1f2f6b', .6)
    o += f'<path d="M0 {H * .78}Q{W * .3} {H * .66} {W * .6} {H * .74}T{W} {H * .7}V{H}H0Z" fill="url(#sn)"/>'
    s = H / 900 * 1.35; x, y = W * .64, H * .79
    o += pines(W, H * 1.0, 1.0, H * .3, 8, '#101a45', 1.1, (.48, .80)).replace(f'<rect y="{H - 2:.0f}"', f'<rect y="{H + 9}"')
    o += f'<circle cx="{x}" cy="{y - 60 * s}" r="{H * .36}" fill="url(#l)" opacity=".7"/><g transform="translate({x} {y}) scale({s})"><rect x="-110" y="-100" width="220" height="100" fill="#3a1f26"/><path d="M-145 -96L0 -190L145 -96Z" fill="#f4f6ff"/><rect x="60" y="-190" width="26" height="60" fill="#4c2a31"/><rect x="54" y="-198" width="38" height="14" rx="6" fill="#f4f6ff"/><rect x="-80" y="-74" width="52" height="44" fill="#ffc861"/><rect x="34" y="-74" width="52" height="44" fill="#ffc861"/><path d="M-54 -74V-30M-80 -52H-28M60 -74V-30M34 -52H86" stroke="#3a1f26" stroke-width="5"/><rect x="-16" y="-70" width="34" height="70" fill="#22121a"/><path d="M73 -205q-14 -26 4 -44t-2 -46" fill="none" stroke="#dfe5ff" stroke-width="13" stroke-linecap="round" opacity=".5"/></g>'
    r = random.Random(3)
    return o + ''.join(f'<circle cx="{r.random() * W:.0f}" cy="{r.random() * H:.0f}" r="{r.uniform(1.5, 5) * H / 900:.1f}" fill="#fff" opacity="{r.uniform(.3, .9):.2f}"/>' for _ in range(110))


def pitch(W, H):
    """A football broadcast, for the live picture."""
    r = random.Random(2)
    o = f'<defs>{lin("s", (0, "#0a1530"), (1, "#1c3566"))}{lin("p", (0, "#1f7a3e"), (1, "#2fa552"))}{rad("l", "#eaf4ff", .95, .25)}</defs><rect width="{W}" height="{H}" fill="url(#s)"/>'
    for i in range(1500):
        y = H * r.uniform(.10, .36); o += f'<circle cx="{r.random() * W:.0f}" cy="{y:.0f}" r="{H * .0055:.1f}" fill="{r.choice(["#c23b4a", "#e9e9f2", "#2b4f9c", "#d9a441", "#3c4a6e", "#8d97b8"])}" opacity="{r.uniform(.35, .9):.2f}"/>'
    o += f'<rect y="{H * .355}" width="{W}" height="{H * .045}" fill="#101c3a"/>' + ''.join(f'<rect x="{W * (.02 + k * .165):.0f}" y="{H * .362}" width="{W * .15:.0f}" height="{H * .031}" fill="{c}"/>' for k, c in enumerate(['#e94f5c', '#4f7bea', '#f0b83c', '#3ab795', '#8b5cf0', '#e94f5c']))
    o += f'<rect y="{H * .4}" width="{W}" height="{H}" fill="url(#p)"/>'
    for k in range(-6, 12, 2):
        a = lambda u, d: W * .5 + (u - 3) * W * (.13 + d * .17); o += f'<path d="M{a(k, 0):.0f} {H * .4}L{a(k + 1, 0):.0f} {H * .4}L{a(k + 1, 1):.0f} {H}L{a(k, 1):.0f} {H}Z" fill="#fff" opacity=".06"/>'
    o += f'<g fill="none" stroke="#fff" stroke-width="{H * .005}" opacity=".85"><path d="M0 {H * .43}H{W}M{W * .56} {H * .43}L{W * .62} {H}"/><ellipse cx="{W * .585}" cy="{H * .66}" rx="{W * .13}" ry="{H * .1}"/></g>'
    s = H / 900
    for x, y, c, d in ((.42, .56, '#e94f5c', '#fff'), (.49, .74, '#e94f5c', '#fff'), (.62, .60, '#f4f6ff', '#22335f'), (.70, .78, '#f4f6ff', '#22335f'), (.80, .55, '#e94f5c', '#fff'), (.36, .82, '#f4f6ff', '#22335f'), (.88, .70, '#f4f6ff', '#22335f'), (.26, .60, '#e94f5c', '#fff'), (.55, .50, '#f4f6ff', '#22335f'), (.93, .52, '#e94f5c', '#fff')):
        k = s * (.45 + y * .75); f = r.choice([-1, 1])
        o += f'<g transform="translate({W * x:.0f} {H * y:.0f}) scale({k * f:.2f} {k:.2f})"><ellipse cy="4" rx="34" ry="8" fill="#0c3d1e" opacity=".5"/><path d="M-4 -46L-20 -20L-30 0M6 -46L22 -26L16 0" stroke="#e8b48f" stroke-width="10" fill="none" stroke-linecap="round"/><path d="M-14 -62H16L18 -38H-15Z" fill="{d}"/><path d="M-17 -108Q0 -116 17 -108L15 -58H-15Z" fill="{c}"/><path d="M-16 -104L-34 -78M16 -104L36 -86" stroke="{c}" stroke-width="10" stroke-linecap="round"/><circle cy="-126" r="12" fill="#b9805e"/><path d="M-12 -128a12 12 0 0 1 24 0z" fill="#2a1a17"/></g>'
    return o + f'<circle cx="{W * .525}" cy="{H * .735}" r="{H * .0095}" fill="#fff"/>' + ''.join(f'<circle cx="{W * x}" cy="{H * .05}" r="{H * .22}" fill="url(#l)"/>' for x in (.12, .5, .88))


ART = dict(aurora=aurora, ferry=ferry, neon=neon, dunes=dunes, fog=fog, ring=ring, cabin=cabin, pitch=pitch)
if __name__ == '__main__':
    out = sys.argv[1]
    W, H = 2560, 1440
    with sync_playwright() as p:
        b = p.chromium.launch(); pg = b.new_page(viewport={'width': W, 'height': H})
        for n, f in ART.items():
            pg.set_content(f'<style>body{{margin:0}}</style><svg width="{W}" height="{H}" viewBox="0 0 {W} {H}" style="display:block">{f(W, H)}</svg>')
            pg.screenshot(path=f'{out}/scene-{n}.jpg', type='jpeg', quality=86)
