"""BeatPeck short • tattooed heavy metal coach facing -Y."""
from math import cos, exp, pi, sin

import bpy
from mathutils import Vector, Matrix


def build_teacher():
    scene = bpy.context.scene
    collection = bpy.data.collections.new('Coach | metal')
    scene.collection.children.link(collection)

    def material(name, color, rough=.45, metal=0):
        rgb = [int(color[j:j+2], 16) / 255 for j in (0, 2, 4)]
        rgba = tuple(v / 12.92 if v < .04045 else ((v+.055)/1.055)**2.4 for v in rgb) + (1,)
        m = bpy.data.materials.new('Coach | ' + name)
        m.diffuse_color = rgba
        m.use_nodes = True
        bsdf = m.node_tree.nodes.get('Principled BSDF')
        if bsdf:
            bsdf.inputs['Base Color'].default_value = rgba
            bsdf.inputs['Roughness'].default_value = rough
            bsdf.inputs['Metallic'].default_value = metal
        return m

    def obj(name, parent=None, loc=(0,0,0), data=None, mat=None):
        ob = bpy.data.objects.new('Coach | '+name, data)
        collection.objects.link(ob)
        ob.parent = parent
        ob.location = loc
        if mat:
            ob.data.materials.append(mat)
        return ob

    def mesh(name, parent, loc, verts, faces, mat, smooth=False):
        me = bpy.data.meshes.new('Coach | '+name)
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
        curve = bpy.data.curves.new('Coach | '+name,'CURVE')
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


    skin=material('Honey','E79663')
    rose=material('Apricot','D9744B')
    lip=material('Coral','FF6A70')
    cavity=material('Red velvet','4D162B')
    black=material('Licorice','1C1120')
    hair=material('Espresso','321C2C')
    lock=material('Cherry','57253B')
    amber=material('Candy red','F54434')
    gold=material('Plectrum','FFC041',.26,.36)
    chrome=material('Steel','CAD6DE',.27,.68)
    pale=material('Enamel','FFF2D4',.3)
    white=material('White','FFFAF2',.26)
    vest=material('Canvas','1C1C29',.7)
    leather=material('Boot','251E2A',.33)
    jeans=material('Denim','35405A')
    trim=material('Piping','575574')
    tattoo=material('India ink','20304A')
    ruby=material('Scarlet ink','BE2942')
    case=material('Spearmint','61E6C4')
    glass=material('Glass','101A30',.18,.18)
    root=obj('Teacher')
    bounce=obj('Bounce',root)
    torso=obj('Core',bounce,(0,0,1.66))
    core=obj('Back',torso,(0,0,-1.66))
    face=obj('Head',core,(0,-.14,4.25))
    sphere('hips',bounce,(0,0,1.51),(.75,.49,.38),jeans)
    for s in (-1,1):
        boot=obj('Gait',bounce,(s*.54,-.04,0))
        boot.rotation_euler.z=s*.22
        pill('thigh',bounce,(s*.34,0,1.53),(s*.48,-.09,.94),.37,jeans)
        pill('calf',bounce,(s*.48,-.09,1.03),(s*.54,-.03,.42),.31,jeans)
        box('sole',boot,(0,-.15,.106),(.75,1.07,.203),black,.09)
        box('sole rim',boot,(0,-.15,.168),(.742,1.063,.073),trim,.035)
        box('steel toe',boot,(0,-.2,.308),(.734,.98,.38),leather,.17)
        cyl('biker boots',boot,(0,0,.33),(0,0,.686),.35,leather,.043)
        for i in range(2):
            cyl('strap',boot,(0,0,.43+i*.173),(0,0,.516+i*.173),.362,vest,.02)
            box('buckle',boot,(.16*s,-.32,.475+i*.173),(.174,.071,.089),chrome,.012)
        for i in range(3):
            box('treads',boot,(0,-.47+.242*i,.05),(.748,.135,.1),black,.021)
    sphere('singlet',core,(0,0,2.31),(.906,.57,.937),vest)
    sphere('chest',core,(0,-.018,2.885),(1.126,.655,.671),vest)
    sphere('traps',core,(0,.02,3.24),(.998,.508,.413),skin)
    for s in [-1,1]:
        sphere('tank strap',core,(s*.743,-.024,3.077),(.292,.479,.497),vest,s*.085)
        pipe('piping',core,[(s*.68,-.29,3.47),(s*.829,-.425,3.23),(s*.95,-.37,2.89)],.025,trim)
    sphere('belt',core,(0,0,1.72),(.846,.565,.235),leather)
    box('heavy buckle',core,(0,-.565,1.72),(.53,.088,.266),chrome,.052)
    box('inset',core,(0,-.615,1.72),(.407,.04,.162),black,.025)
    for i in (-3,-2,-1,1,2,3):
        a=.21*i+.2*(1 if i>0 else -1)
        sphere('belt stud',core,(.842*sin(a),-.555*cos(a),1.72),(.046,.046,.046),chrome)
    for s in (-1,1):
        pipe('chain',core,[(.72*s,-.31,3.48),(.62*s,-.536,3.2),(.394*s,-.652,2.965),(0,-.707,2.795)],.026,chrome)
        for i in range(3):
            x=(.72-.075*i)*s
            sphere('rivet',core,(x,-.501-.052*i,3.14-.068*i),(.037,.037,.037),chrome)
    # Crossed bolts appliqued to the black tank.
    emblem=obj('Band logo',core,(0,-.645,2.52))
    emblem.rotation_euler.x=-.20
    for s in (-1,1):
        plate('thunder',emblem,[(s*x,z) for x,z in [(.21,.21),(.65,.4),(.48,.081),(.652,.09),(.23,-.319),(.37,-.055),(.219,-.06)]],.016,.07,amber,.017)
    sphere('skull',emblem,(0,-.03,.02),(.323,.069,.263),pale)
    box('jaw',emblem,(0,-.03,-.174),(.381,.08,.24),pale,.038)
    for s in (-1,1):
        sphere('skull eyes',emblem,(s*.132,-.097,.022),(.094,.022,.073),black,-s*.34)
        box('teeth',emblem,(s*.058,-.076,-.252),(.018,.017,.084),black,.008)
    plate('nasal',emblem,[(0,-.054),(-.055,-.137),(.055,-.137)],-.122,-.09,black,.007)
    # Hair, beard, two-tone pompadour and biker earrings.
    sphere('neck',core,(0,0,3.507),(.52,.48,.554),skin)
    sphere('mane',face,(0,.283,-.019),(1.061,.779,1.04),hair)
    sphere('cheeks',face,(0,-.03,-.029),(.999,.847,.956),skin)
    sphere('beard',face,(0,-.168,-.442),(.915,.747,.624),hair)
    for s in [-1,1]:
        sphere('ear',face,(s*.981,-.103,-.08),(.206,.172,.291),skin)
        sphere('ear lobe',face,(s*1.065,-.235,-.08),(.08,.04,.137),rose)
        pipe('hoop',face,[(s*(1.071+.119*cos(a*pi/8)),-.213-.061*cos(a*pi/8),-.352+.14*sin(a*pi/8)) for a in range(17)],.031,gold)
        for i in range(3):
            pipe('flowing hair',face,[(s*.71,.04+i*.13,.699,.81),(s*.978,.136+i*.135,.163,1.23),
                (s*(1.063-.021*i),.217+i*.16,-.536,1.20),(s*(1.305-.116*i),.271+i*.17,-1.04-.12*i,.055)],.206,lock if i==1 else hair)
        pipe('sideburn',face,[(s*.799,-.381,.519,.599),(s*.845,-.444,.214),(s*.806,-.465,-.314,.6)],.154,hair)
        for i in range(3):
            pipe('beard curl',face,[(s*(.692-.251*i),-.53-.099*i,-.46,.5),(s*(.57-.197*i),-.582-.085*i,-.75,.86),
                  (s*(.53-.211*i),-.421-.061*i,-.951-.072*i,.044)],.168,hair if i!=1 else lock)
    sphere('pompadour',face,(0,.01,.651),(.966,.845,.494),hair)
    for i in range(-3,4):
        x=i*.213
        z=.53-.034*abs(i)
        pipe('flame',face,[(x,-.57+.029*i*i,z,.48),(x*.878,-.448+.026*i*i,.846-.023*i*i,.95),
              (x*.84,-.031,1.104-.028*i*i,.724),(x*.849+.108,.475,1.334-.048*i*i,.044)],.267,amber if i==0 else lock if i in (-2,2) else hair)
    for i in range(3):
        pipe('red fringe',face,[(-.072+i*.115,-.681,.526,.16),(-.139+i*.123,-.682,.879,.98),
             (.011+i*.132,-.264,1.221,.55),(.07+i*.138,.208,1.33,.03)],.094,amber)
    # The whites and irises compress independently for blinks and shock.
    eyes=[];brows=[];lids=[];pupils=[]
    for s in (-1,1):
        eye=obj('Blink',face,(s*.352,-.824,.011))
        eye.rotation_euler.z=s*.28
        sphere('sclera',eye,(0,0,0),(.268,.115,.224),white)
        pupil=obj('Look',eye,(0,-.108,0))
        sphere('pupil',pupil,(0,0,0),(.104,.048,.143),black)
        sphere('highlight',pupil,(-.027,-.046,.061),(.034,.011,.034),white)
        brow=obj('Arch',face,(s*.355,-.839,.246))
        brow.rotation_euler.z=s*.33
        pipe('eyebrow',brow,[(-s*.239,-.037,-.018,.74),(-s*.048,-.055,.013,1),
             (s*.181,-.026,.043,.826),(s*.352,.106,.018,.084)],.092,hair)
        lid=obj('Resting',face,(s*.367,-.852,.018))
        lid.rotation_euler.z=s*.303
        pipe('resting eye',lid,[(-s*.204,0,0,.23),(0,-.018,-.078),(s*.235,.043,.002,.25)],.042,hair)
        eyes.append(eye);pupils.append(pupil);brows.append(brow);lids.append(lid)
        sphere('blush',face,(s*.63,-.695,-.211),(.116,.021,.058),rose).rotation_euler.z=s*.61
        pipe('mustache',face,[(s*.028,-.949,-.251,.58),(s*.244,-.927,-.266,.917),(s*.443,-.832,-.29,.568),(s*.59,-.758,-.215,.06)],.093,lock)
    sphere('nose',face,(0,-.92,-.148),(.194,.157,.125),skin)
    mouth=obj('Shout',face,(0,-.934,-.509))
    sphere('mouth rim',mouth,(0,0,0),(.39,.048,.217),black)
    sphere('throat',mouth,(0,-.028,-.01),(.356,.045,.183),cavity)
    sphere('tongue',mouth,(0,-.068,-.097),(.206,.012,.075),lip)
    box('teeth',mouth,(0,-.073,.099),(.563,.037,.093),pale,.018)
    smile=pipe('grin',face,[(-.26,-.932,-.411,.12),(-.09,-.969,-.48),(.13,-.971,-.465),(.292,-.915,-.374,.17)],.056,white)

    # Motifs wrap around the bicep ellipsoids in surface coordinates.
    def inkwork(parent,r,h,side,fore=False):
        def point(x,z):
            k=(max(.001,1-z*z))**.5*r*1.004
            return (side*sin(x)*k,-cos(x)*k,z*h)
        def ribbon(pts,w,c=tattoo):
            pipe('body art',parent,[point(x,y) for x,y in pts],w,c)
        for i in (-1,1):
            ribbon([(j*.15,i*.602) for j in range(-13,14)],.033)
            ribbon([(j*.15,i*.709) for j in range(-13,14)],.014)
            for b in (0,1,2):
                off=i*(b*.66+.585)
                ribbon([(off+i*x,y) for x,y in [(-.237,.414),(.105,.28),(.23,-.052),(.097,-.296),(-.14,-.158),(-.124,.038),(.027,-.04)]],.028 if fore else .035,ruby if b==1 else tattoo)
        if fore:
            ribbon([(-.47,.29),(.109,.03),(-.21,-.045),(.42,-.31)],.056)
        else:
            for j in range(5):
                a=j*2*pi/5
                ribbon([(.421*cos(a+b)*abs(cos(2.5*b)),.365*sin(a+b)*abs(cos(2.5*b))) for b in (-.512,-.298,0,.298,.512)],.037,ruby)
            ribbon([(.156*cos(a*pi/7),.139*sin(a*pi/7)) for a in range(15)],.055)
    arms=[]
    for s in (-1,1):
        sphere('deltoid',core,(s*1.016,0,3.046),(.502,.495,.507),skin)
        upper=obj('Bicep',core)
        lower=obj('Forearm',core)
        hand=obj('Fist',core)
        sphere('muscle',upper,(0,0,0),(.47,.47,.727),skin)
        sphere('forearm',lower,(0,0,0),(.357,.357,.632),skin)
        inkwork(upper,.47,.727,s)
        inkwork(lower,.357,.632,s,True)
        cyl('gauntlet',lower,(0,0,-.512),(0,0,-.243),.363,leather,.042)
        for j in range(10):
            a=j*pi/5
            sphere('stud',lower,(.365*cos(a),.365*sin(a),-.373),(.065,.065,.067),chrome)
        sphere('palm',hand,(0,0,0),(.298,.263,.314),skin)
        for j in range(4):
            sphere('finger',hand,(s*(j-1.5)*.121,-.172,-.077),(.087,.115,.144),skin)
        sphere('thumb',hand,(-s*.202,-.167,.069),(.128,.119,.15),skin,.45*s)
        arms.append((upper,lower,hand))
    phone=obj('Handset',core)
    box('case',phone,(0,0,0),(.5,.106,.88),case,.048)
    box('screen',phone,(0,-.055,0),(.454,.026,.81),glass,.012)
    box('speaker',phone,(0,-.073,.358),(.13,.014,.029),black,.006)
    for j,h in enumerate((.107,.231,.335,.187,.072)):
        box('equalizer',phone,((j-2)*.069,-.074,0),(.042,.016,h),case,.006)
    box('nav',phone,(0,-.074,-.356),(.162,.01,.018),white,.004)
    def ease(x):
        x=max(0,min(1,x))
        return x*x*(3-2*x)
    def show(o,b):o.scale=(1,1,1) if b else (.0001,)*3
    def set_bone(o,p,q):
        z=(p-q).normalized()
        x=Vector((0,-1,0)).cross(z).normalized()*-1
        o.rotation_mode='QUATERNION'
        o.rotation_quaternion=Matrix((x,z.cross(x),z)).transposed().to_quaternion()
        o.location=(p+q)/2
    def pose(t,mode,talk=0):
        nap=mode in ('sleep','peace')
        tired=mode=='tired'; cool=mode=='cool'; call=mode=='phone'
        shock=mode=='shock'; rage=mode=='rage'; throw=mode=='throw'
        mild=sin(t*3.6)
        tremor=sin(t*43)
        shockrise=exp(-((t-.176)/.115)**2) if shock else 0
        wind=ease(t/.56)-ease((t-.56)/.24) if throw else 0
        release=ease((t-.56)/.24) if throw else 0
        jump=(.225*abs(sin(t*10)) if rage else 0)+.262*shockrise
        bounce.location.z=jump
        torso.rotation_euler.y=wind*-.16+.042*mild*(not throw)+.065*tremor*rage
        torso.location.z=1.65+.027*mild-.148*tired-.12*nap+.01*release
        face.rotation_euler.x=(.186 if nap else -.238 if tired else -.06)+(.1*sin(t*7) if cool else .06*mild)+.119*shockrise+.049*rage*tremor
        face.rotation_euler.y=(-.34 if nap else .16 if call else -.129 if tired else 0)+.047*mild+.079*rage*tremor
        face.rotation_euler.z=.085*sin(t*3)+.105*cool-.159*wind
        blink=exp(-((t%2.9-1.167)/.071)**2)
        sh=shock or rage or call or throw
        for i,s in enumerate((-1,1)):
            eyes[i].scale=(.0001,)*3 if nap else (1,1,max(.037, (1.27 if sh else .55 if tired else .92)*(1-blink)))
            pupils[i].scale=(.48 if shock or rage else .64 if call else 1,1,.49 if sh else .9)
            pupils[i].location.x=.038*cool+.042*throw+.023*tremor*rage-.032*s
            show(lids[i],nap)
            brows[i].location.z=.386 if sh else .211 if tired else .291+.037*s*cool
            brows[i].rotation_euler.y=s*(.19 if shock or nap else .31 if tired else -.491 if rage or throw else -.186)
        show(smile,(cool or mode=='peace') and talk<.08)
        op=.22+.77*talk
        if sh:op=max(op,.83+.068*mild if shock else .35+.15*sin(t*21) if rage else .2)
        if nap:op=.19+.24*(1+mild)
        if (cool or mode=='peace') and talk<.08:op=.0001
        mouth.scale=(.404 if nap else .586 if shock or call else 1.207 if rage else .854,1,op*1.19 if sh else op)
        if op<.001:mouth.scale=(.001,)*3
        for i,(upper,lower,hand) in enumerate(arms):
            s=i*2-1
            p=Vector((s*1.026,0,3.084))
            e=Vector((s*(1.35+.035*mild),-.073,2.198))
            h=Vector((s*1.22,-.518,1.433+.053*mild))
            if cool and s>0:
                e=Vector((1.424,-.157,2.267))
                h=Vector((.905,-.917,2.625+.104*sin(6*t)))
            if call and s>0:
                e=Vector((1.735,-.387,3.185))
                h=Vector((1.461,-.687,3.99))
            if rage or shock:
                e=Vector((s*(1.848+.066*tremor),-.167,3.388+.154*sin(13*t+s)))
                h=Vector((s*(1.676+.167*sin(t*17+s)),-.523,4.242+.199*sin(13*t+s)))
            if throw and s>0:
                a=Vector((1.844,-.176,3.293+.149*wind))
                b=Vector((1.675,-.468,4.135+.189*wind))
                e=a.lerp(Vector((1.928,-.17,3.22)),release)
                h=b.lerp(Vector((2.773,-.372,3.416)),release)
            set_bone(upper,p,e);set_bone(lower,e,h);hand.location=h
            hand.rotation_euler.y=(.53*s if sh else .12*s)
            if s>0:
                phone.location=h+Vector((-.199 if call else .113,-.219,.231))
                phone.rotation_euler=(0,.142+.37*release,-.71 if call else -.073)
                show(phone,call or (throw and t<.8))
    pose(0,'cool')
    return root,pose

