"""BeatPeck short • a sunlit room for an electric guitar lesson."""
from math import cos, exp, pi, sin

import bpy
from mathutils import Vector, Matrix


def build_classroom():
    scene = bpy.context.scene
    collection = bpy.data.collections.new('Classroom')
    scene.collection.children.link(collection)

    def material(name, color, rough=.45, metal=0, light=0):
        rgb = [int(color[j:j+2], 16) / 255 for j in (0, 2, 4)]
        rgba = tuple(v / 12.92 if v < .04045 else ((v+.055)/1.055)**2.4 for v in rgb) + (1,)
        m = bpy.data.materials.new('Class | ' + name)
        m.diffuse_color = rgba
        m.use_nodes = True
        bsdf = m.node_tree.nodes.get('Principled BSDF')
        if bsdf:
            bsdf.inputs['Base Color'].default_value = rgba
            bsdf.inputs['Roughness'].default_value = rough
            bsdf.inputs['Metallic'].default_value = metal
            if light:
                bsdf.inputs['Emission Color'].default_value = rgba
                bsdf.inputs['Emission Strength'].default_value = light
        return m

    def obj(name, parent=None, loc=(0,0,0), data=None, mat=None):
        ob = bpy.data.objects.new('Class | '+name, data)
        collection.objects.link(ob)
        ob.parent = parent
        ob.location = loc
        if mat:
            ob.data.materials.append(mat)
        return ob

    def mesh(name, parent, loc, verts, faces, mat, smooth=False):
        me = bpy.data.meshes.new('Class | '+name)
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
        curve = bpy.data.curves.new('Class | '+name,'CURVE')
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


    root=obj('Studio')
    wood=material('Walnut','7A4135')
    light=material('Maple','E69B57')
    tan=material('Honey','C67937')
    oak=material('Oak','B66A36')
    dark=material('Coffee','542D2C')
    brass=material('Bronze','F2AD48',.33,.35)
    silver=material('Silver','B8C9C9',.32,.65)
    ink=material('Tolex','211D29',.56)
    graphite=material('Woven fabric','433F4B',.78)
    ebony=material('Ebony','13121C')
    linen=material('Canvas','ECCD91',.82)
    aqua=material('Velvet','195461',.84)
    paper=material('Paper','FFF4D0',.8)
    coral=material('Red','E95738')
    deep=material('Burgundy','7A303A')
    blue=material('Steel blue','467681')
    board=material('Chalkboard','163F41',.94)
    chalk=material('Chalk','F7F9CA',light=.27)
    staff=material('Ruling','77B1A1',light=.15)
    pink=material('Rose chalk','FF8E7A',light=.34)
    sun=material('Yellow chalk','FFCA58',light=.29)
    led=material('Indicator','F83714',light=3)
    def hoop(name,parent,x,y,z,r,thick,mat):
        pipe(name,parent,[(x+r*cos(i*pi/16),y,z+r*sin(i*pi/16)) for i in range(33)],thick,mat)
    def disc(parent,x,y,z,r,mat,d=.04):
        cyl('Disc',parent,(x,y,z),(x,y-d,z),r,mat,min(.016,.4*d))
    box('Wall',root,(0,3.758,7),(28,.316,14),dark)
    for i in range(-33,34):
        box('Slat',root,(.407*i,3.482,6.8),(.349,.174,13.6),[light,tan,light,oak,light][i%5],.03)
    box('Skirting',root,(0,3.336,.227),(28,.244,.454),wood,.042)
    box('Floor',root,(0,-5.51,-.129),(28,18.4,.184),wood)
    for i in range(-12,13):
        box('Floorboard',root,(i*1.143,-5.52,-.057),(1.138,18.4,.114),[tan,light,tan,oak][i%4],.014)
    rug=obj('Lesson rug',root,(0,-.32,0))
    for j,(c,d) in enumerate([(deep,0),(coral,.136),(linen,.196),(deep,.25),(aqua,.437),(blue,.505)]):
        box('Rug',rug,(0,0,.002+j*.002),(7.8-2*d,4.315-2*d,.018),c,.008)
    for s in (-1,1):
        for i in range(-10,11):
            box('Lozenge',rug,(.321*i,1.804*s,.021),(.144,.144,.007),linen,.003).rotation_euler.z=pi/4
    # Chalkboard framed in honey wood, complete with chalk and felt eraser.
    b=obj('Lesson',root,(0,3.19,5.189))
    box('Board',b,(0,0,0),(5.88,.203,3.58),board,.056)
    for s in (-1,1):
        box('Frame',b,(0,-.077,1.797*s),(6.193,.29,.173),light,.033)
        box('Frame',b,(3*s,-.082,0),(.187,.294,3.627),light,.034)
        box('Inner frame',b,(0,-.148,1.654*s),(5.801,.037,.042),tan,.015)
        box('Inner frame',b,(2.874*s,-.148,0),(.047,.037,3.331),tan,.015)
    box('Tray',b,(0,-.319,-1.78),(6.196,.547,.122),oak,.037)
    box('Felt',b,(1.748,-.335,-1.636),(.685,.332,.145),graphite,.04)
    box('Wood block',b,(1.748,-.334,-1.518),(.694,.32,.119),light,.026)
    for i,c in enumerate((pink,chalk,sun)):
        cyl('Chalk',b,(.032+.409*i,-.372,-1.652),(.36+.409*i,-.371,-1.652),.058,c)
    def stroke(points,r=.027,c=chalk):
        pipe('Chalk stroke',b,[(x,-.14,z) for x,z in points],r,c)
    for i in range(-2,3):
        stroke([(-2.601,.21+i*.248),(2.635,.21+i*.248)],.012,staff)
    for x in (-2.574,2.47,2.585):
        stroke([(x,-.299),(x,.708)],.019,staff)
    # Treble clef, notes and beams, plus four subdivision counts.
    stroke([(-2.129,-.691),(-1.91,-.628),(-1.874,-.409),(-2.184,.799),(-2.097,1.14),
        (-1.99,1.217),(-1.905,.926),(-2.174,.454),(-2.366,.177),(-2.341,-.122),
        (-2.012,-.293),(-1.768,-.165),(-1.833,.106),(-2.108,.094),(-2.123,-.072)],.043)
    sphere('Clef tail',b,(-2.129,-.14,-.633),(.086,.03,.083),chalk)
    def four(x,z,h,c):
        for pts in [[(.22,.47),(-.34,-.16)], [(-.34,-.16),(.39,-.16)],[(.22,.37),(.22,-.49)]]:
            stroke([(x+u*h,z+v*h) for u,v in pts],.032,c)
    four(-1.289,.502,.523,sun)
    four(-1.289,-.073,.523,sun)
    for j,x in enumerate((-.679,.185,1.043,1.915)):
        paired=j in (1,3)
        z=[-.18,.067,-.058,.215][j]
        for i in range(2 if paired else 1):
            xx=x+i*.403
            sphere('Notehead',b,(xx,-.139,z+.126*i),(.151,.038,.106),chalk,-.318)
            stroke([(xx+.12,z+.126*i),(xx+.12,z+.904+.122*i)],.034)
        if paired:stroke([(x+.111,z+.87),(x+.535,z+.993)],.071)
        stroke([(x,-.562),(x,-.714)],.025,pink)
    stroke([(-.786,-.953),(-.673,-.878),(-.673,-1.273)],.041,sun)
    stroke([(.044,-.962),(.213,-.877),(.286,-.968),(.13,-1.134),(.051,-1.25),(.312,-1.25)],.038,sun)
    stroke([(.905,-.93),(1.066,-.879),(1.162,-.986),(1.047,-1.05),(1.169,-1.144),(1.074,-1.263),(.899,-1.218)],.037,sun)
    four(1.923,-1.072,.409,sun)
    # Backline cabinet. Twin recessed loudspeaker cones, screws and an amp head.
    amp=obj('Combo',root,(-3.557,2.31,0))
    amp.rotation_euler.z=.148
    box('Speaker',amp,(0,0,1.365),(2.283,1.296,2.652),ink,.133)
    box('Grille',amp,(0,-.622,1.384),(2.088,.106,2.392),graphite,.043)
    for j in (-1,1):
        z=1.366+j*.555
        disc(amp,0,-.666,z,.533,ebony)
        disc(amp,0,-.70,z,.446,ink)
        disc(amp,0,-.742,z,.151,ebony)
        hoop('Rim',amp,0,-.713,z,.486,.022,wood)
        for i in (-1,1):
            disc(amp,.901*i,-.682,1.375+1.051*j,.049,silver)
            box('Cap',amp,(1.009*i,-.603,1.366+1.18*j),(.261,.217,.249),ink,.05)
    box('Header',amp,(0,0,2.956),(2.043,1.071,.571),ink,.095)
    box('Console',amp,(0,-.535,2.926),(1.878,.081,.35),brass,.042)
    for i in range(7):
        disc(amp,.209*(i-2.56),-.579,2.94,.074,ink,.064)
        box('Tick',amp,(.209*(i-2.56),-.647,2.984),(.015,.015,.05),paper,.005)
    disc(amp,-.787,-.58,2.94,.048,led)
    for s in (-1,1):
        box('Foot',amp,(s*.816,0,.077),(.34,.884,.151),ink,.05)
    # A gold record and a smaller single.
    for x,z,r in [(-4.154,5.334,.759),(5.637,4.781,.754)]:
        box('Frame',root,(x,3.253,z),(2.16,.21,2.385),ink,.042)
        box('Mount',root,(x,3.116,z),(1.996,.108,2.214),deep,.035)
        disc(root,x,3.032,z+.139,r,brass)
        for i in range(3):
            hoop('Groove',root,x,2.991,z+.139,r*(.678+.112*i),.009,tan)
        disc(root,x,2.985,z+.139,.244,ink)
        disc(root,x,2.937,z+.139,.046,light)
        box('Plaque',root,(x,3.002,z-.833),(1.084,.136,.19),brass)

    # Archtop on a wooden stand.
    base=obj('Stand',root,(3.326,1.965,.084))
    base.rotation_euler.z=-.206
    for s in (-1,1):
        cyl('Feet',base,(0,.146,.43),(s*.581,-.362,.01),.064,ink)
        cyl('Stand',base,(0,.15,.409),(s*.343,-.358,.441),.069,ink)
    cyl('Post',base,(0,.21,.147),(0,.21,3.479),.052,silver)
    cyl('Feet',base,(0,.146,.43),(0,.689,.01),.064,ink)
    g=obj('Guitar',base,(0,-.051,1.102))
    g.rotation_euler=(0,-.125,0)
    half=[(0,-.979),(.346,-.929),(.616,-.82),(.751,-.573),(.772,-.344),(.661,-.082),
          (.483,.124),(.437,.311),(.552,.571),(.506,.798),(.362,.943),(.172,1.011),(0,1.026)]
    form=half+[(-x,z) for x,z in reversed(half[1:-1])]
    plate('Sides',g,form,-.279,.098,wood,.05)
    plate('Binding',g,form,-.32,-.211,paper,.027)
    plate('Soundboard',g,[(x*.973,z*.977) for x,z in form],-.346,-.279,light,.027)
    disc(g,0,-.345,.263,.348,dark,.016)
    disc(g,0,-.36,.263,.313,paper,.017)
    disc(g,0,-.378,.263,.278,ebony,.021)
    box('Bridge',g,(0,-.378,-.513),(.708,.071,.126),dark,.03)
    box('Saddle',g,(0,-.424,-.493),(.368,.029,.037),paper,.015)
    box('Neck',g,(0,-.26,1.814),(.282,.259,2.201),wood,.051)
    box('Fretboard',g,(0,-.388,1.785),(.289,.046,2.257),dark,.018)
    for j in range(14):
        z=2.872-(1-2**(-(j+1)/12))*3.412
        box('Fret',g,(0,-.426,z),(.285,.019,.018),silver,.008)
        if j in (2,4,6,8,11):
            disc(g,0,-.424,z+.065,.029,paper,.012)
    box('Headstock',g,(0,-.271,3.302),(.425,.215,.852),oak,.073)
    for s in [-1,1]:
        for j in range(3):
            z=3.081+.231*j
            cyl('Machine',g,(s*.139,-.291,z),(s*.281,-.291,z),.023,silver)
            sphere('Button',g,(s*.305,-.291,z),(.058,.047,.082),paper)
            disc(g,s*.136,-.385,z,.041,silver,.043)
            x=s*(.027+j*.042)
            pipe('String',g,[(x,-.442,-.491),(x,-.447,2.903),(s*.137,-.434,z)],.005,paper)
    for i,(w,m) in enumerate(((1.58,blue),(1.38,deep),(1.609,ink))):
        book=obj('Book',root,(-3.669,2.341,3.341+i*.199))
        book.rotation_euler.z=.12-.126*i
        box('Cover',book,(0,0,0),(w,.882,.182),m,.035)
        box('Pages',book,(0,-.034,0),(w-.094,.847,.101),linen,.014)
    return root

