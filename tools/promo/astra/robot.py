"""Original mechanical metronome mascot for the BeatPeck short.

Blender 5.x. Native geometry, no external assets. The public animation method
takes local shot time in seconds and never changes the returned root object.
"""
import math

import bpy
from mathutils import Vector

pi, sin, cos = math.pi, math.sin, math.cos


def _material(name, color, rough=.36, metal=.08, emission=0):
    key = 'Patrol | ' + name
    old = bpy.data.materials.get(key)
    if old:
        return old
    mat = bpy.data.materials.new(key)
    rgb = [int(color[i:i+2], 16) / 255 for i in (0, 2, 4)]
    rgba = tuple(v / 12.92 if v < .04045 else ((v + .055) / 1.055) ** 2.4
                 for v in rgb) + (1,)
    mat.diffuse_color = rgba
    mat.roughness = rough
    mat.metallic = metal
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get('Principled BSDF')
    bsdf.inputs['Base Color'].default_value = rgba
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Metallic'].default_value = metal
    if emission:
        bsdf.inputs['Emission Color'].default_value = rgba
        bsdf.inputs['Emission Strength'].default_value = emission
    return mat


def _node(name, parent, location, mesh=None):
    obj = bpy.data.objects.new('Patrol | ' + name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.parent = parent
    obj.location = location
    if mesh is None:
        obj.empty_display_size = .08
    return obj


def _mesh(name, parent, loc, mat, points, faces):
    data = bpy.data.meshes.new('Patrol | ' + name)
    data.from_pydata(points, [], faces)
    data.update()
    data.materials.append(mat)
    for polygon in data.polygons:
        polygon.use_smooth = True
    return _node(name, parent, loc, data)


def _spow(value, exponent):
    return math.copysign(abs(value)**exponent, value)


def _shape(name, parent, loc, size, mat, shape=.55, taper=0, steps=36,
           depth=None):
    """A rounded, closed superellipsoid with a tapered front silhouette."""
    sx, sy, sz = (s / 2 for s in size)
    depth = shape if depth is None else depth
    points, faces = [(0, -sy, 0)], []
    rings = max(12, steps // 2)
    for k in range(1, rings):
        ang = pi * (k / rings - .5)
        y, r = _spow(sin(ang), depth), _spow(cos(ang), depth)
        for j in range(steps):
            a = 2*pi*j / steps
            z = r * _spow(sin(a), shape)
            x = r * _spow(cos(a), shape) * (1 - taper*z)
            points.append((x*sx, y*sy, z*sz))
    points.append((0, sy, 0))
    for j in range(steps):
        n = (j + 1) % steps
        faces.append((0, 1+j, 1+n))
        for k in range(rings - 2):
            a = 1 + steps*k
            faces.append((a+j, a+j+steps, a+n+steps, a+n))
        a = 1 + (rings-2) * steps
        faces.append((a+n, a+j, len(points)-1))
    return _mesh(name, parent, loc, mat, points, faces)


def _orb(name, parent, loc, diam, mat):
    if isinstance(diam, (float, int)):
        diam = (diam,) * 3
    return _shape(name, parent, loc, diam, mat, 1, steps=24)


def _bar(name, parent, pos, width, height, mat):
    return _shape(name, parent, pos, (width, width, height), mat,
                  .48, steps=20, depth=.76)


def _plate(name, parent, pos, radius, thickness, mat):
    return _shape(name, parent, pos, (2*radius, thickness, 2*radius),
                  mat, 1, steps=48, depth=.15)


def _ease(a, b, t):
    u = max(0, min(1, (t-a)/(b-a)))
    return u*u*(3-2*u)


def _pulse(t, at, width):
    return math.exp(-((t-at)/width)**2)


def build_robot(show_sign=False):
    mint = _material('Baked enamel', '43E4CA', .28, .13)
    aqua = _material('Sea green trim', '0D9B97', .32, .23)
    bright = _material('Porcelain', 'DBFFF3', .30, .05)
    navy = _material('Rubber', '122B44', .46, .07)
    dark = _material('Glass', '09203A', .19, .18)
    edge = _material('Instrument case', '215670', .24, .33)
    gold = _material('Brass', 'FFC05A', .29, .43)
    lemon = _material('Warm dial', 'FFE39D', .30, .22)
    coral = _material('Coral', 'FF4865', .32, .04, .11)
    pale = _material('Lamp', 'E4FFF9', .25, .02, 2.2)
    diode = _material('Meter LED', '6FFFF4', .30, .03, 1.3)
    white = _material('Disc legend', 'FFF7E7', .32, .04, .45)
    rim = _material('Red rim', 'A6224A', .30, .12)
    root = _node('Metronome', None, (0, 0, 0))
    body = _node('Spring suspension', root, (0, 0, 0))
    for side in (-1, 1):
        x = .39 * side
        shoe = _node('Boot', root, (x, -.015, 0))
        shoe.rotation_euler.z = side*.12
        _shape('Soft sole', shoe, (0, -.08, .086), (.48, .62, .16), navy, .54)
        _shape('Shoe', shoe, (0, -.083, .175), (.49, .625, .23), bright, .62)
        _shape('Toe cap', shoe, (0, -.28, .177), (.46, .27, .20), mint, .64)
        _shape('Shoe mark', shoe, (0, -.408, .173), (.19, .025, .05), aqua, .65)
        _bar('Sock', shoe, (0, .005, .32), .25, .36, navy)
        _shape('Cuff', shoe, (0, 0, .332), (.32, .335, .13), aqua, .46)

    # A turquoise two-piece enclosure with a small belt of brass trim.
    _shape('Bottom bumper', body, (0, .015, .47), (1.44, .88, .265), navy, .46)
    _shape('Copper seam', body, (0, -.006, .513), (1.49, .9, .18), gold, .42)
    _shape('Tapered shell', body, (0, 0, 1.235), (1.45, .985, 1.605),
           mint, .42, .17, 52, .48)
    _shape('Visor seal', body, (0, -.411, 1.39), (1.353, .25, .984),
           aqua, .56, .048, 44, .58)
    _shape('Face rim', body, (0, -.48, 1.397), (1.30, .215, .922),
           edge, .60, .035, 44)
    _shape('Face glass', body, (0, -.529, 1.395), (1.231, .215, .85),
           dark, .64, .042, 48)
    eyes, eyebrows, cheeks = [], [], []
    for side in (-1, 1):
        x = side * .246
        eyes.append(_shape('Luminous eye', body, (x, -.635, 1.40),
                           (.157, .043, .235), pale, .91, steps=28))
        eyebrows.append(_shape('Eyebrow', body, (x, -.632, 1.593),
                                (.202, .03, .031), diode, .67, steps=20))
        cheeks.append(_shape('Rose light', body, (side*.408, -.606, 1.244),
                             (.097, .037, .040), coral, .74, steps=20))
    # A curved LED smile under the eyes, one continuous piece.
    smile = _node('Smile', body, (0, -.638, 1.235))
    for i in range(5):
        u = (i-2)/2
        seg = _shape('Smile line', smile, (.047*u, 0, .018*u*u),
                     (.035, .017, .019), diode, .85, steps=16)
        seg.rotation_euler.y = -.62*u
    _shape('Speaker inset', body, (0, -.479, .731), (.691, .082, .246), aqua, .6)
    _shape('Speaker grille', body, (0, -.505, .732), (.646, .072, .201), navy, .58)
    meter = []
    for i in range(7):
        meter.append(_bar('Meter bar', body, ((i-3)*.074, -.547, .733),
                          .036, .133, gold if i in (0, 6) else diode))
    for side in (-1, 1):
        _plate('Belly screw', body, (side*.557, -.454, .714), .042, .044, gold)
        _plate('Belly recess', body, (side*.557, -.477, .714), .014, .013, navy)
    # Traditional metronome hand above the enclosure, plus a weighted slider.
    _shape('Needle mount', body, (0, 0, 2.01), (.43, .41, .132), navy, .56)
    _plate('Pivot', body, (0, -.012, 2.06), .126, .303, gold)
    _plate('Pivot inset', body, (0, -.166, 2.06), .079, .022, navy)
    _plate('Pivot screw', body, (0, -.183, 2.06), .037, .016, lemon)
    pointer = _node('Metronome hand', body, (0, 0, 2.059))
    _bar('Brass stem', pointer, (0, 0, .274), .071, .535, gold)
    _shape('Weight', pointer, (0, -.003, .386), (.225, .146, .205), gold, .45, .10)
    _shape('Weight stripe', pointer, (0, -.078, .385), (.182, .014, .043),
           lemon, .65, steps=20)
    _orb('Stem tip', pointer, (0, 0, .538), .117, coral)

    arms = []
    for s in (-1, 1):
        anchor = Vector((s*.711, -.028, 1.145))
        _orb('Shoulder bearing', body, anchor, (.34, .36, .36), navy)
        _plate('Shoulder disc', body, (s*.771, -.155, 1.146), .135, .15, aqua)
        _plate('Shoulder rivet', body, (s*.776, -.235, 1.145), .064, .032, bright)
        parts = [_bar('Arm segment', body, (0, 0, 0), d, 1, mat)
                 for d, mat in [(.168, edge), (.211, mint)]]
        elbow = _orb('Elbow bearing', body, (0, 0, 0), .222, gold)
        hand = _node('Mitten', body, (0, 0, 0))
        _shape('Porcelain grip', hand, (0, 0, 0), (.275, .285, .305), bright, .73)
        _orb('Thumb', hand, (-s*.094, -.098, .032), (.117, .124, .157), mint)
        arms.append((s, anchor, parts, elbow, hand))

    if show_sign:
        sign = _node('Signal paddle', body, (0, 0, 0))
        _bar('Paddle stem', sign, (0, .051, .204), .088, .72, navy)
        _bar('Paddle collar', sign, (0, .051, .224), .106, .088, gold)
        _plate('Paddle rim', sign, (0, 0, .61), .418, .122, rim)
        _plate('Paddle face', sign, (0, -.028, .61), .399, .112, coral)
        _plate('Paddle border', sign, (0, -.085, .61), .358, .013, white)
        _plate('Paddle centre', sign, (0, -.095, .61), .330, .016, coral)
        _shape('Exclamation stroke', sign, (0, -.111, .683),
               (.113, .032, .292), white, .49, -.15, steps=24)
        _plate('Exclamation dot', sign, (0, -.115, .446), .061, .025, white)

    def animate(t, mode='idle'):
        caught = mode == 'caught'
        bye = mode == 'bye'
        phase = t * pi / .6
        push = _ease(.46, 1.07, t) if caught else 0.
        pop = _pulse(t, 1.053, .108) if caught else 0.
        wave = _ease(.1, .61, t) * (1 - _ease(3.26, 3.83, t)) if bye else 0.
        # Rotate close to the base, so the feet stay planted when it sways.
        lean = (.017 if caught else .049) * sin(phase)
        lean -= .072*push + .093*pop + .055*wave
        nod = .055 * cos(phase * 2) if mode == 'nod' else .017*sin(phase*2)
        if caught:
            nod += .07*_pulse(t, .41, .14) - .06*pop
        body.rotation_euler = (nod, lean, .047*sin(phase*.51) - .05*push)
        body.location = (-.48*sin(lean), .45*sin(nod),
                         .018*(1-cos(phase*2)) + .073*pop)
        pointer.rotation_euler.y = .535 * sin(phase + .31) + .12*pop
        for i, bar in enumerate(meter):
            bar.scale.z = .31 + .69*abs(cos(phase + i*1.5))**3
        blink = max(_pulse(t, .36, .057), _pulse(t, 2.77, .061),
                    _pulse(t, 4.52, .069))
        for j, s in enumerate((-1, 1)):
            eye, brow = eyes[j], eyebrows[j]
            close = max(blink, _pulse(t, 1.44, .12) if caught and s == 1 else 0.)
            eye.scale.z = max(.085, 1 - .97*close) * (1-.18*push + .09*pop)
            eye.location.x = s*.246 + (.027*push if caught else .014*sin(phase))
            eye.location.z = 1.389 + .01*cos(phase) + .016*pop
            brow.rotation_euler.y = s*(-.22*push - .086 + .07*sin(phase))
            brow.location.z = 1.594 - .043*push + .037*pop + .01*cos(phase+s)
            cheeks[j].scale.x = 1+.14*cos(phase*2)
        smile.scale.z = 1 - 1.32*push + .39*wave
        for s, anchor, parts, elbow, hand in arms:
            a = .085*sin(phase+s) + .24
            b = .19*sin(phase+.4+s) + .52
            if s > 0:
                a += 1.18*push + .14*pop + wave*1.39
                b += 1.85*push + .16*pop + wave*(2.20 + .50*sin(phase*2.24))
            else:
                b -= push*.32
            joint = anchor + Vector((s*.335*sin(a), -.054, -.335*cos(a)))
            wrist = joint + Vector((s*.312*sin(b), -.109, -.312*cos(b)))
            for part, p, q in zip(parts, (anchor, joint), (joint, wrist)):
                d = q-p
                part.location = (p+q)*.5
                part.scale.z = d.length + .022
                part.rotation_mode = 'QUATERNION'
                part.rotation_quaternion = d.to_track_quat('Z', 'Y')
            elbow.location = joint
            hand.location = wrist
            hand.rotation_euler.y = -s*b
            if s == 1 and show_sign:
                sign.location = wrist + Vector((.033, -.015, 0))
                sign.rotation_euler = (.035, 1.23*(1-push)+.043-.12*pop,
                                       -.47*(1-push)-.09)
        return None

    animate(0, 'caught' if show_sign else 'idle')
    return root, animate
