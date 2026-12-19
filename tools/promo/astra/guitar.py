"""Original toy-studio guitarist. Blender coordinates: camera toward +Y, Z up."""
from math import cos, exp, pi, sin

import bpy
from mathutils import Vector


def build_guitarist():
    scene = bpy.context.scene
    collection = bpy.data.collections.new('Guitarist | studio session')
    scene.collection.children.link(collection)

    def material(name, color, rough=.45, metal=0):
        rgb = [int(color[j:j+2], 16) / 255 for j in (0, 2, 4)]
        rgba = tuple(v / 12.92 if v < .04045 else ((v+.055)/1.055)**2.4 for v in rgb) + (1,)
        m = bpy.data.materials.new('G | ' + name)
        m.diffuse_color = rgba
        m.use_nodes = True
        bsdf = m.node_tree.nodes.get('Principled BSDF')
        if bsdf:
            bsdf.inputs['Base Color'].default_value = rgba
            bsdf.inputs['Roughness'].default_value = rough
            bsdf.inputs['Metallic'].default_value = metal
        return m

    skin = material('warm terracotta', 'E7996C', .52)
    cheek = material('peach blush', 'DF7959')
    nose = material('cinnamon', 'CD6748')
    hair = material('espresso', '392435')
    curls = material('toasted chestnut', '4F2C38')
    hairlight = material('copper highlight', '72413C')
    ink = material('black coffee', '241829')
    navy = material('midnight', '1C2944')
    blue = material('denim', '304466')
    denim = material('jeans highlights', '435A78')
    saffron = material('saffron fleece', 'FFA52B', .65)
    cuff = material('ribbed amber', 'DF751B')
    bright = material('lemon stitch', 'FFCC53')
    bone = material('buttercream', 'FFF0D3')
    brass = material('honey brass', 'FFB74D', .3, .45)
    silver = material('brushed silver', 'B7C8D1', .28, .72)
    teal = material('mint ice', '5EDDD1', .34)
    darkgreen = material('dark teal', '0E646D', .38)
    red = material('coral lacquer', 'FA5148', .24, .15)
    burgundy = material('oxblood binding', '942E3B', .4)
    rosewood = material('rosewood', '63343A')
    maple = material('maple', 'EAA558')
    white = material('ivory', 'FFF9EF')

    def obj(name, parent=None, loc=(0,0,0), data=None, mat=None):
        ob = bpy.data.objects.new('G | '+name, data)
        collection.objects.link(ob)
        ob.parent = parent
        ob.location = loc
        if mat:
            ob.data.materials.append(mat)
        return ob

    def mesh(name, parent, loc, verts, faces, mat, smooth=False):
        me = bpy.data.meshes.new('G | '+name)
        me.from_pydata(verts, [], faces)
        me.update()
        if smooth:
            for f in me.polygons:
                f.use_smooth = True
        return obj(name, parent, loc, me, mat)

    spheres = {}

    def sphere(name, parent, loc, size, mat, tilt=0):
        if mat not in spheres:
            n, h = 24, 14
            v = [(0,0,-1)]
            for j in range(1,h):
                a = pi*(j/h-.5)
                v += [(cos(a)*cos(2*pi*i/n),cos(a)*sin(2*pi*i/n),sin(a)) for i in range(n)]
            v.append((0,0,1))
            f = [(0,1+(i+1)%n,1+i) for i in range(n)]
            for j in range(h-2):
                p = 1+j*n
                f += [(p+i,p+(i+1)%n,p+n+(i+1)%n,p+n+i) for i in range(n)]
            p = 1+(h-2)*n
            f += [(p+i,p+(i+1)%n,len(v)-1) for i in range(n)]
            ob = mesh(name,parent,loc,v,f,mat,True)
            spheres[mat] = ob.data
        else:
            ob = obj(name,parent,loc,spheres[mat])
        ob.scale = size
        ob.rotation_euler.y = tilt
        return ob

    def bevel(o, radius, segments=3):
        if radius > 0:
            b = o.modifiers.new('Rolled edges','BEVEL')
            b.width = radius
            b.segments = segments
            b.harden_normals = True
            o.modifiers.new('Face normals','WEIGHTED_NORMAL')
        return o

    def box(name,parent,loc,size,mat,r=.025):
        x,y,z = [a*.5 for a in size]
        v = [(-x,-y,-z),(x,-y,-z),(x,y,-z),(-x,y,-z),
             (-x,-y,z),(x,-y,z),(x,y,z),(-x,y,z)]
        f = [(3,2,1,0),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)]
        return bevel(mesh(name,parent,loc,v,f,mat), r)

    def pipe(name,parent,points,width,mat):
        curve = bpy.data.curves.new('G | '+name,'CURVE')
        curve.dimensions = '3D'
        curve.resolution_u = 6
        curve.bevel_depth = width
        curve.bevel_resolution = 3
        curve.use_fill_caps = True
        sp = curve.splines.new('BEZIER')
        sp.bezier_points.add(len(points)-1)
        for p,co in zip(sp.bezier_points,points):
            p.co = co[:3]
            p.handle_left_type = p.handle_right_type = 'AUTO'
            if len(co)>3:
                p.radius = co[3]
        return obj(name,parent,data=curve,mat=mat)

    def cyl(name,parent,a,b,r,mat,edge=.01):
        a,b = Vector(a),Vector(b)
        d = b-a
        n = 28
        v = [(r*cos(i*2*pi/n),r*sin(i*2*pi/n),z*d.length*.5) for z in (-1,1) for i in range(n)]
        f = [(i,(i+1)%n,n+(i+1)%n,n+i) for i in range(n)]
        f += [tuple(reversed(range(n))),tuple(range(n,2*n))]
        ob = mesh(name,parent,(a+b)*.5,v,f,mat)
        ob.rotation_mode = 'QUATERNION'
        ob.rotation_quaternion = d.to_track_quat('Z','Y')
        return bevel(ob,edge,2)

    def pill(name,parent,a,b,r,mat):
        a,b = Vector(a),Vector(b)
        d = b-a
        ob = sphere(name,parent,(a+b)*.5,(r,r,d.length*.5+r*.72),mat)
        ob.rotation_mode = 'QUATERNION'
        ob.rotation_quaternion = d.to_track_quat('Z','Y')
        return ob

    def plate(name,parent,path,front,back,mat,edge=.025):
        # Plane in XZ. The counter-clockwise face normal points toward camera.
        area = sum(a[0]*b[1]-a[1]*b[0] for a,b in zip(path,path[1:]+path[:1]))
        if area < 0:
            path = path[::-1]
        n = len(path)
        v = [(x,y,z) for y in (front,back) for x,z in path]
        f = [tuple(range(n)),tuple(reversed(range(n,2*n)))]
        f += [(i,i+n,n+(i+1)%n,(i+1)%n) for i in range(n)]
        return bevel(mesh(name,parent,(0,0,0),v,f,mat),edge)

    def spline(points,steps=5):
        result = []
        for i in range(len(points)):
            p0,p1,p2,p3 = [points[j%len(points)] for j in (i-1,i,i+1,i+2)]
            for j in range(steps):
                t = j/steps
                result.append(tuple(.5*((2*b)+(-a+c)*t+(2*a-5*b+4*c-d)*t*t+
                    (-a+3*b-3*c+d)*t*t*t) for a,b,c,d in zip(p0,p1,p2,p3)))
        return result

    root = obj('SESSION')
    upper = obj('sway pivot',root,(0,0,1.59))
    rig = obj('player',upper,(0,0,-1.59))
    head = obj('head joint',rig,(0,-.14,3.225))
    face = obj('face',head,(0,0,.48))

    # Stool and relaxed seated legs.
    cyl('stool cushion',(root),(0,.04,1.10),(0,.04,1.31),.75,navy,.075)
    cyl('stool hem',root,(0,.04,1.09),(0,.04,1.15),.722,teal,.017)
    cyl('stool',root,(0,.08,.08),(0,.08,1.14),.101,silver,.01)
    cyl('base',root,(0,.08,.012),(0,.08,.105),.55,navy,.035)
    sphere('hips',root,(0,-.01,1.50),(.80,.64,.36),blue)
    for s in (-1,1):
        knee = (s*.69,-.665 if s<0 else -.91,1.42 + (.06 if s==1 else 0))
        ankle = (s*.68,-.69 if s<0 else -.75,.37)
        pill('jeans thigh',root,(s*.34,-.04,1.54),knee,.325,blue)
        pill('jeans calf',root,knee,ankle,.255,blue)
        sphere('knee',root,knee,(.315,.31,.289),blue)
        pipe('denim seam',root,[(s*.92,knee[1]-.08,1.44),(s*.914,knee[1]-.05,1.22),(s*.87,-.84,.59)],.013,denim)
        cyl('rolled hem',root,(s*.68,-.79,.43),(s*.68,-.82,.56),.25,denim,.025)
        sock = obj('shoe pivot',root,(s*.68,-.77,.0))
        sock.rotation_euler.z = s*.20
        box('rubber sole',sock,(0,-.17,.103),(.57,.98,.182),bone,.085)
        box('sneaker',sock,(0,-.133,.228),(.555,.843,.335),darkgreen,.15)
        box('toe cap',sock,(0,-.49,.238),(.553,.34,.279),teal,.125)
        for j in range(3):
            box('laces',sock,(0,-.38+j*.082,.391),(.31,.041,.046),bone,.019)

    # Oversized hood and fleece body.
    sphere('hood back',rig,(0,.07,2.90),(.885,.702,.47),cuff)
    sphere('hood rim',rig,(0,-.055,2.974),(.82,.633,.318),saffron)
    sphere('sweatshirt',rig,(0,-.04,2.31),(.872,.665,.963),saffron)
    sphere('lower fleece',rig,(0,-.035,1.89),(.824,.647,.491),saffron)
    cyl('neck',rig,(0,-.10,2.92),(0,-.10,3.40),.335,skin,.05)
    for s in (-1,1):
        pipe('hood folded edge',rig,[(s*.73,-.25,3.00,.62),(s*.54,-.555,2.95,1),
             (s*.2,-.65,2.78,.45)],.137,bright)
        sphere('eyelet',rig,(s*.224,-.67,2.793),(.055,.025,.055),cuff)
        pipe('drawcord',rig,[(s*.225,-.692,2.795),(s*.26,-.739,2.624),
             (s*.20,-.765,2.478+.04*s)],.024,bone)
        cyl('drawcord end',rig,(s*.2,-.765,2.502+.04*s),(s*.20,-.765,2.399+.04*s),.032,brass)

    # Soft round cheeks, lifted brows and contented closed eyelids.
    sphere('head',face,(0,-.016,-.027),(.695,.637,.723),skin)
    for s in (-1,1):
        sphere('ear',face,(s*.64,-.045,-.042),(.15,.129,.21),skin)
        c = sphere('blush',face,(s*.415,-.522,-.158),(.103,.018,.045),cheek,s*.015)
        c.rotation_euler.z = s*.59
        pipe('eyelid',face,[(s*.111,-.638,-.009,.45),(s*.237,-.621,-.064),
             (s*.370,-.56,-.019,.62)],.029,ink)
        pipe('brow',face,[(s*.113,-.597,.142,.65),(s*.224,-.58,.183),
             (s*.371,-.483,.161,.28)],.045,hair)
    sphere('nose',face,(0,-.651,-.164),(.108,.08,.073),skin)
    pipe('smirk',face,[(-.153,-.601,-.290,.5),(-.049,-.598,-.338),
        (.058,-.595,-.342),(.18,-.599,-.278,.5)],.023,ink)
    for j in range(5):
        x = (j-2)*.053
        pipe('stubble',face,[(x-.008,-.530+.05*abs(x),-.481+.34*abs(x),.45),
             (x+.006,-.509+.05*abs(x),-.514+.34*abs(x),.75)],.014,hairlight)
    # Small swept curls, with a thick headphone arch behind them.
    sphere('hair cap',face,(0,.045,.32),(.726,.628,.531),hair)
    for x,y,z,w,d,h,roll in [
        (-.56,-.24,.345,.175,.291,.357,-.25),(.54,-.21,.389,.193,.296,.36,.25),
        (-.405,-.43,.493,.285,.242,.249,-.2),(-.17,-.493,.572,.34,.262,.25,-.30),
        (.135,-.502,.555,.294,.259,.225,.38),(.39,-.42,.491,.251,.23,.18,.55),
        (-.28,-.241,.714,.329,.267,.19,-.25),(.106,-.302,.698,.288,.25,.206,.1)]:
        sphere('quiff',face,(x,y,z),(w,d,h),curls,roll)
    pipe('forelock',face,[(-.506,-.655,.511,.1),(-.340,-.723,.637,.91),
          (-.128,-.716,.698,.14)],.022,hairlight)
    arch = [(.812*cos(pi*i/12),.003,.081+.851*sin(pi*i/12)) for i in range(13)]
    pipe('headband',face,arch,.09,navy)
    pipe('headband stripe',face,[(x*1.067,y-.01,z*1.054) for x,y,z in arch],.048,teal)
    for s in (-1,1):
        cyl('padding',face,(s*.632,-.038,.02),(s*.809,-.038,.02),.316,ink,.064)
        cyl('earcup',face,(s*.760,-.038,.02),(s*.902,-.038,.02),.31,navy,.048)
        cyl('headphone rim',face,(s*.895,-.038,.02),(s*.932,-.038,.02),.258,teal,.017)
        cyl('earcup shell',face,(s*.914,-.038,.02),(s*.985,-.038,.02),.215,darkgreen,.028)
        cyl('earcup coin',face,(s*.973,-.038,.02),(s*.993,-.038,.02),.112,brass,.009)
        box('hinge',face,(s*.838,-.279,.24),(.11,.077,.21),teal,.033)

    guitar = obj('electric',rig,(-.45,-1.025,1.855))
    guitar.rotation_euler.y = -.233
    contour = spline([(-.95,.02),(-.85,.425),(-.59,.602),(-.244,.591),(.067,.443),
        (.392,.489),(.728,.63),(.846,.55),(.687,.348),(.581,.153),(.625,-.009),
        (.711,-.17),(.79,-.333),(.629,-.419),(.241,-.344),(-.025,-.401),
        (-.322,-.58),(-.681,-.535),(-.886,-.319)])
    plate('binding',guitar,contour,-.087,.113,burgundy,.036)
    plate('lacquer',guitar,contour,-.134,.078,red,.042)
    # Neck, fretboard and hardware. Six distinct strings.
    box('maple neck',guitar,(1.421,-.07,0),(2.066,.177,.26),maple,.043)
    box('fingerboard',guitar,(1.387,-.165,0),(2.106,.055,.223),rosewood,.017)
    headstock = spline([(2.403,.12),(2.72,.156),(2.984,.143),(3.036,.058),
                       (2.991,-.048),(2.739,-.099),(2.441,-.121)])
    plate('headstock',guitar,headstock,-.171,-.024,maple,.018)
    box('nut',guitar,(2.415,-.205,0),(.035,.044,.232),bone,.008)
    for i in range(18):
        x = 2.415-3.087*(1-2**(-(i+1)/12))
        box('nickel fret',guitar,(x,-.197,0),(.012,.012,.216),silver,.004)
        if i+1 in (3,5,7,9,12,15,17):
            for z in ([-.047,.047] if i==11 else [0]):
                cyl('inlay',guitar,(x+.053,-.194,z),(x+.053,-.198,z),.021,bone,.001)
    for i in range(6):
        x = 2.49+.085*i
        cyl('peg',guitar,(x,-.114,.094),(x,-.114,.194),.017,silver,.004)
        sphere('tuner',guitar,(x,-.114,.20),(.034,.033,.043),silver)
        cyl('post',guitar,(x,-.17,.064),(x,-.211,.064),.022,silver,.003)
    guard = spline([(-.458,.258),(-.018,.276),(.401,.300),(.55,.18),(.453,-.029),
         (.476,-.204),(.129,-.24),(-.249,-.384),(-.499,-.345),(-.597,-.189)])
    plate('pickguard',guitar,guard,-.158,-.13,bone,.009)
    for x in (-.235,.083,.356):
        box('pickup rim',guitar,(x,-.176,0),(.125,.041,.312),navy,.019)
        for j in range(6):
            cyl('pole piece',guitar,(x,-.191,(j-2.5)*.042),(x,-.2,(j-2.5)*.042),.012,silver,.002)
    box('tremolo',guitar,(-.528,-.18,0),(.149,.070,.286),silver,.021)
    for j in range(6):
        z = (j-2.5)*.038
        pipe('steel string',guitar,[(-.565,-.221,z),(2.426,-.221,z*.83)],.00385,white)
    for x,z in [(-.41,-.265),(-.19,-.293),(.01,-.228)]:
        cyl('gold dial',guitar,(x,-.153,z),(x,-.225,z),.053,brass,.012)
        cyl('dial top',guitar,(x,-.221,z),(x,-.232,z),.035,bone,.004)

    # Fretting hand, tucked elbow and short fingers wrapped over fingerboard.
    pill('fretting sleeve',rig,(.621,-.14,2.713),(1.003,-.43,1.712),.293,saffron)
    pill('folded elbow',rig,(1.004,-.45,1.771),(1.181,-.952,2.095),.23,saffron)
    cyl('left knit cuff',rig,(1.142,-.789,1.966),(1.178,-.95,2.092),.202,cuff,.043)
    sphere('fretting palm',guitar,(1.658,-.052,-.112),(.219,.161,.22),skin)
    sphere('thumb',guitar,(1.514,-.096,.109),(.075,.098,.114),skin)
    for i in range(4):
        x = 1.524+i*.091
        pill('fretting finger',guitar,(x,-.205,-.151),(x+.024,-.255,.011+.033*sin(.86*i)),.051,skin)
    # Picking arm rotates at the elbow. The pick stays just above the strings.
    pill('strumming sleeve',rig,(-.575,-.114,2.77),(-1.167,-.943,2.291),.304,saffron)
    arm = obj('picking elbow',rig,(-1.158,-1.071,2.324))
    sphere('elbow fold',arm,(0,0,0),(.281,.269,.271),saffron)
    pill('forearm',arm,(.009,-.046,-.011),(.399,-.276,-.207),.219,saffron)
    cyl('knit wrist',arm,(.321,-.237,-.165),(.484,-.294,-.249),.185,cuff,.038)
    sphere('picking hand',arm,(.578,-.314,-.318),(.186,.135,.171),skin,.41)
    for i in range(3):
        sphere('knuckle',arm,(.61+i*.044,-.36,-.413+i*.046),(.076,.087,.063),skin,.2)
    sphere('pick thumb',arm,(.67,-.417,-.308),(.115,.065,.067),skin,.38)
    plate('pick',arm,[(.68,-.37),(.777,-.354),(.756,-.476)],-.382,-.358,teal,.01)

    def animate(t):
        phase = 2*pi*t/.6
        punch = exp(-((t-3.41)/.24)**2)
        upper.rotation_euler.y = .029*sin(phase*.5-.31)-.018
        upper.location.z = 1.59+.025*cos(phase+.5)+.034*punch
        head.rotation_euler.x = -.029+.109*cos(phase-.66)+.20*punch
        head.rotation_euler.y = -.096+.081*sin(phase*.5+.43)-.08*punch
        head.rotation_euler.z = -.04+.092*sin(phase*.25-.33)
        arm.rotation_euler.y = .088+.33*sin(phase+.05)+.039*sin(phase*2)
        arm.rotation_euler.x = -.051+.027*cos(phase)
    animate(0)
    return root,animate
