"""The persistent pupil. Guitar mesh and helpers adapted from ../astra/guitar.py. Blender coordinates: camera toward +Y, Z up."""
from math import cos, exp, pi, sin

import bpy
from mathutils import Vector


def build_kid():
    scene = bpy.context.scene
    collection = bpy.data.collections.new('Pupil | end of lesson')
    scene.collection.children.link(collection)

    def material(name, color, rough=.45, metal=0):
        rgb = [int(color[j:j+2], 16) / 255 for j in (0, 2, 4)]
        rgba = tuple(v / 12.92 if v < .04045 else ((v+.055)/1.055)**2.4 for v in rgb) + (1,)
        m = bpy.data.materials.new('K | ' + name)
        m.diffuse_color = rgba
        m.use_nodes = True
        bsdf = m.node_tree.nodes.get('Principled BSDF')
        if bsdf:
            bsdf.inputs['Base Color'].default_value = rgba
            bsdf.inputs['Roughness'].default_value = rough
            bsdf.inputs['Metallic'].default_value = metal
        return m

    skin = material('warm terracotta', 'FAB580', .52)
    cheek = material('peach blush', 'FF7865')
    nose = material('cinnamon', 'CD6748')
    hair = material('espresso', '2A1A28')
    curls = material('toasted chestnut', '402536')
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
        ob = bpy.data.objects.new('K | '+name, data)
        collection.objects.link(ob)
        ob.parent = parent
        ob.location = loc
        if mat:
            ob.data.materials.append(mat)
        return ob

    def mesh(name, parent, loc, verts, faces, mat, smooth=False):
        me = bpy.data.meshes.new('K | '+name)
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
        curve = bpy.data.curves.new('K | '+name,'CURVE')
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

    root = obj('Student')
    torso = obj('body bounce',root)
    chin = obj('tilt',torso,(0,-.052,2.20))
    head = obj('head',chin,(0,0,.49))
    def squash(ob,scale):
        ob.scale = (scale,)*3
        return ob
    legs=[]
    for s in (-1,1):
        leg = obj('hip pivot',root,(s*.244,0,.885))
        legs.append((s,leg))
        pill('jeans',leg,(0,.0,.04),(s*.042,0,-.543),.21,blue)
        cyl('rolled cuff',leg,(s*.042,-.015,-.571),(s*.042,-.015,-.45),.185,denim,.026)
        cyl('sock',leg,(s*.042,-.015,-.666),(s*.042,-.015,-.528),.133,bone,.013)
        shoe=obj('sneaker',leg,(s*.05,-.062,-.885))
        shoe.rotation_euler.z=s*.19
        box('sole',shoe,(0,-.066,.073),(.433,.698,.145),bone,.069)
        box('trainer',shoe,(0,-.044,.186),(.419,.616,.238),darkgreen,.108)
        box('toe',shoe,(0,-.282,.154),(.42,.223,.156),teal,.074)
        for i in range(3):box('lace',shoe,(0,-.202+.076*i,.302),(.214,.039,.025),bone,.011)
    sphere('trousers',torso,(0,0,.915),(.47,.335,.23),blue)
    sphere('yellow hoodie',torso,(0,0,1.506),(.529,.415,.654),saffron)
    sphere('hoodie hem',torso,(0,0,1.133),(.496,.411,.179),cuff)
    sphere('hood',torso,(0,.059,1.944),(.583,.47,.33),cuff)
    sphere('hood ribbing',torso,(0,.047,1.999),(.566,.487,.308),saffron)
    for s in (-1,1):
        pipe('collar',torso,[(s*.47,-.156,2.012,.54),(s*.31,-.338,1.93),(s*.022,-.418,1.871,.56)],.083,bright)
        pipe('drawcord',torso,[(s*.113,-.43,1.876),(s*.133,-.44,1.755),(s*.103,-.438,1.592+s*.038)],.018,bone)
        sphere('knot',torso,(s*.103,-.438,1.592+s*.038),(.023,.023,.045),brass)
    pipe('woven guitar strap',torso,[(-.33,-.48,1.572),(-.501,-.28,1.876),(-.436,.108,2.014),(-.28,.413,1.846),(.08,.42,1.306),(.36,-.031,1.22),(.125,-.51,1.37)],.086,navy)
    pipe('strap piping',torso,[(-.336,-.547,1.584),(-.516,-.363,1.876),(-.498,.108,2.048)],.015,teal)
    # Bowl cut and one springy cowlick. Eyes are mounted separately for glances.
    sphere('cheeks',head,(0,0,-.015),(.814,.725,.745),skin)
    sphere('hair at nape',head,(0,.19,.045),(.843,.697,.797),hair)
    sphere('crown',head,(0,.002,.373),(.849,.765,.51),hair)
    tuft=obj('cowlick',head,(-.06,-.032,.797))
    pipe('loop',tuft,[(0,0,-.015,1.45),(-.04,-.023,.16),(-.176,-.042,.244,.73),(-.301,-.034,.203,.07)],.046,hair)
    pipe('sprout',tuft,[(.009,0,-.016,1.1),(.115,-.037,.135),(.192,-.041,.137,.02)],.034,curls)
    # Scalloped fringe.
    for i in range(9):
        a=(i-4)*.333
        x=.67*sin(a)
        y=-.604*cos(a)
        z=.457+.006*cos(i*1.42)
        ob=sphere('bowl cut',head,(x,y,z),(.177,.208,.255+.008*sin(i)),hair if i%2==0 else curls,-.078)
        ob.rotation_euler.z=a
    pipe('silky highlight',head,[(-.478,-.564,.698,.1),(-.317,-.64,.758),(-.188,-.688,.769,.1)],.024,hairlight)
    eyes=[]
    for s in (-1,1):
        sphere('sideburn',head,(s*.727,-.184,.192),(.113,.194,.309),hair)
        sphere('ear',head,(s*.757,-.007,-.128),(.183,.138,.212),skin)
        sphere('ear pink',head,(s*.838,-.107,-.131),(.073,.031,.102),cheek)
        cheekdot=sphere('tomato',head,(s*.477,-.56,-.211),(.141,.036,.076),cheek)
        cheekdot.rotation_euler.z=s*.618
        for j in (-1,0,1):
            x=s*(.454+j*.039)
            sphere('freckles',head,(x,-.595+j*.026,-.212+.013*(j==0)),(.009,.01,.01),nose)
        eye=obj('blink',head,(s*.291,-.673,-.063))
        eye.rotation_euler.z=s*.325
        sphere('eye',eye,(0,0,0),(.157,.067,.16),white)
        pupil=obj('pupil pivot',eye)
        sphere('pupil',pupil,(0,-.063,0),(.083,.032,.095),ink)
        sphere('eye gleam',pupil,(-.028,-.092,.038),(.023,.012,.024),white)
        brow=obj('brow pivot',head,(s*.286,-.68,.127))
        brow.rotation_euler.z=s*.322
        pipe('eyebrow',brow,[(-.089,0,-.017,.6),(0,-.006,0),( .082,0,-.01,.6)],.023,hair)
        eyes.append((s,eye,pupil,brow))
    sphere('button nose',head,(0,-.711,-.20),(.074,.051,.055),skin)
    mouth=obj('vowel',head,(0,-.657,-.35))
    mouth.rotation_euler.x=.408
    sphere('little o',mouth,(0,0,0),(.083,.03,.099),ink)
    sphere('tongue',mouth,(0,-.023,-.047),(.051,.013,.037),cheek)
    guitar = squash(obj('electric',torso,(-.272,-.549,1.317)),.553)
    guitar.rotation_euler.y=-.216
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
    sphere('fretting palm',guitar,(1.658,-.052,-.112),(.219,.161,.22),skin)
    sphere('thumb',guitar,(1.514,-.096,.109),(.075,.098,.114),skin)
    for i in range(4):
        x = 1.524+i*.091
        pill('fretting finger',guitar,(x,-.205,-.151),(x+.024,-.255,.011+.033*sin(.86*i)),.051,skin)
    # Left hand holds the neck. Right arm follows the pick or the telephone.
    pill('fret sleeve',torso,(.364,-.014,1.804),(.585,-.28,1.281),.18,saffron)
    pill('elbow',torso,(.585,-.27,1.277),(.635,-.514,1.424),.142,saffron)
    cyl('cuff',torso,(.604,-.374,1.344),(.637,-.507,1.423),.134,cuff,.023)
    sleeve=sphere('right sleeve',torso,(0,0,0),(1,1,1),saffron)
    forearm=sphere('right sleeve',torso,(0,0,0),(1,1,1),saffron)
    band=cyl('rib cuff',torso,(0,0,-.058),(0,0,.058),.121,cuff,.021)
    elbow=sphere('elbow',torso,(0,0,0),(.16,.16,.16),saffron)
    hand=obj('strum hand',torso)
    sphere('fist',hand,(0,0,0),(.14,.119,.132),skin)
    for i in range(3):
        sphere('knuckle',hand,(.079+.014*i,-.066,-.069+.054*i),(.059,.045,.049),skin)
    sphere('thumb',hand,(.092,-.09,.053),(.076,.051,.053),skin,.21)
    plate('pick',hand,[(.11,.017),(.189,.037),(.169,-.081)],-.101,-.094,teal,.007)
    phone=obj('phone',torso)
    box('mint case',phone,(0,0,0),(.36,.075,.68),teal,.037)
    box('phone back',phone,(0,-.037,0),(.334,.025,.643),navy,.012)
    box('screen',phone,(0,.036,0),(.324,.018,.628),darkgreen,.008)
    box('camera block',phone,(-.098,-.056,.221),(.108,.022,.146),blue,.011)
    for z in (.19,.256):
        cyl('camera lens',phone,(-.098,-.052,z),(-.098,-.079,z),.029,ink,.004)
    for j in range(3):
        box('beat',phone,((j-1)*.044,-.053,.037),(.021,.014,[.081,.146,.096][j]),teal,.006)
    grip=obj('grip',phone)
    sphere('hand',grip,(-.156,-.042,-.127),(.128,.092,.16),skin)
    for i in range(4):
        sphere('grip fingers',grip,(-.093,-.101,-.233+i*.062),(.12,.038,.039),skin,.047)
    sphere('thumb',grip,(-.149,.079,-.072),(.073,.06,.127),skin,.31)
    def link(ob,a,b,r):
        d=b-a
        ob.location=(a+b)*.5
        ob.scale=(r,r,d.length*.5+r*.68)
        ob.rotation_mode='QUATERNION'
        ob.rotation_quaternion=d.to_track_quat('Z','Y')
    def smooth(a):
        a=min(1,max(0,a))
        return a*a*(3-2*a)

    def pose(t,mode,talk=0.0):
        asking=mode=='ask'
        walking=mode=='walk'
        play=mode=='play'
        call=mode=='phone'
        caught=mode=='catch'
        held=call or (caught and t>=.4)
        # A held beat of silence is the pupil's punch line.
        wait=mode=='stare'
        turn=smooth(t/.29)
        dip=smooth((t-.48)/.5) if caught else 0
        wobble=exp(-((t-.49)/.092)**2)*smooth((t-.40)/.07) if caught else 0
        period=t*2*pi/.57
        strum=sin(t*2*pi/.6)
        bob=(-.059*sin(period)**2 if walking else .016*strum if play else .008*sin(t*4))-.055*wobble
        torso.location.z=bob
        for s,leg in legs:
            angle=.475*s*sin(period) if walking else 0
            leg.rotation_euler.x=angle
            leg.location.z=.885*cos(angle)+(.178 if angle>0 else .387)*abs(sin(angle))-.016*abs(sin(angle))+(.087*max(0,s*cos(period)) if walking else 0)
        for s,eye,pupil,brow in eyes:
            blink=exp(-(((t+.36)%2.37-.831)/.048)**2)
            eye.scale.z=1-.942*blink
            pupil.location.x=(-.027*turn if asking else -.014 if call or wait or caught else 0)+.005*sin(2*t)
            pupil.location.z=(.034*turn if asking else -.032 if play else -.042*dip if caught else .015 if wait else 0)
            brow.rotation_euler.y=.26*s*(asking or call)
            brow.location.z=.127+.026*talk+.036*(asking and s>0)+.036*wobble
        lookup=smooth((t-2.77)/.39) if caught else 0
        chin.rotation_euler.x=(-.282*turn if asking else .111 if play else .242*dip-.515*lookup if caught else -.058 if call else -.065)-.044*talk+.024*cos(4*t)
        chin.rotation_euler.y=(-.198*turn+.042*cos(5*t) if asking else -.084 if call else .049*strum if play else .026*sin(2*t)) +.082*wobble
        chin.rotation_euler.z=(-.167*turn if asking else -.076 if caught or wait else 0)+.035*sin(2*t)-.098*lookup
        if lookup:
            chin.rotation_euler.y-=.16*lookup
            for _,_,pupil,_ in eyes:
                pupil.location.z+=.068*lookup
                pupil.location.x-=.022*lookup
        tuft.rotation_euler.y=.21*sin(7*t)+.23*talk+(.61*sin(period) if walking else 0)
        mouth.scale.z=.24+.943*talk+.18*(wait or caught)
        mouth.scale.x=.748+.4*talk
        squash(hand,0.00001 if held else 1)
        squash(phone,1 if held else .00001)
        shoulder=Vector((-.381,-.081,1.831))
        if call:
            phone.location=(-.876,-.39,2.493+.018*sin(4*t))
            phone.rotation_euler=(.064,-.13,-.796)
            joint=Vector((-1.01,-.18,1.777))
            wrist=Vector((-.977,-.345,2.278))
        elif caught:
            phone.location=(-1+.673*dip,-.90-.097*dip,2.12-.336*dip-.084*wobble-bob)
            phone.rotation_euler=(-.234*dip,-.17*sin(pi*dip)-.112*wobble,.169*dip)
            joint=Vector((-.984+.165*dip,-.403,1.72-.181*dip))
            wrist=phone.location+Vector((-.159,-.048,-.17))
            hand.location=wrist
            hand.rotation_euler.y=-1.25
        else:
            armangle=.26*strum if play or walking else .094+.03*sin(t*5)
            joint=Vector((-.704,-.476,1.57))
            wrist=Vector((-.419-.053*sin(armangle*3),-.819,1.378-.171*sin(armangle*4)))
            hand.location=wrist
            hand.rotation_euler.y=armangle+.402
        elbow.location=joint
        link(sleeve,shoulder,joint,.186)
        link(forearm,joint,wrist.lerp(joint,.157),.151)
        band.location=wrist.lerp(joint,.321)
        band.rotation_quaternion=(joint-wrist).to_track_quat('Z','Y')
    pose(0,'ask')
    return root,pose

