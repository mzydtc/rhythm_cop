"""BeatPeck school hallway at the five o’clock bell. Geometry only."""
from math import cos, exp, pi, sin

import bpy
from mathutils import Vector


def build_hall():
    scene = bpy.context.scene
    collection = bpy.data.collections.new('School hall')
    scene.collection.children.link(collection)

    def material(name, color, rough=.45, metal=0, light=0):
        rgb = [int(color[j:j+2], 16) / 255 for j in (0, 2, 4)]
        rgba = tuple(v / 12.92 if v < .04045 else ((v+.055)/1.055)**2.4 for v in rgb) + (1,)
        m = bpy.data.materials.new('Hall | ' + name)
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
        ob = bpy.data.objects.new('Hall | '+name, data)
        collection.objects.link(ob)
        ob.parent = parent
        ob.location = loc
        if mat:
            ob.data.materials.append(mat)
        return ob

    def mesh(name, parent, loc, verts, faces, mat, smooth=False):
        me = bpy.data.meshes.new('Hall | '+name)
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
        curve = bpy.data.curves.new('Hall | '+name,'CURVE')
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

    pale=material('limestone','F5DDB1')
    bone=material('cream','FFEECE')
    ink=material('deep sea','193348')
    vermilion=material('red','ED4D38')
    blue=material('petrol','187985')
    light=material('lake','45AEAE')
    ocean=material('teal','2B979F')
    sea=material('glass','92D7ED',light=.31)
    sky=material('shine','CDF5F4',light=.45)
    gold=material('honey','FFBA4D')
    wood=material('cedar','C1713C')
    tawny=material('biscuit','E99C53')
    steel=material('silver','BECED4',.28,.35)
    leaf=material('jade','2C8B6A')
    bud=material('spring','93C958')
    basket=material('clay','E87646')
    slate=material('grout','A69781')
    root=obj('hallway')
    box('subfloor',root,(0,-1,-.137),(26,16,.216),slate,0)
    for i in range(-7,8):
        for j in range(-4,3):
            box('tile',root,(i*1.59,.25+1.59*j,-.073),(1.58,1.58,.146),bone if (i+j)%2==0 else pale,.012)
    box('stucco',root,(0,3.73,5),(26,.26,10),bone,0)
    box('panel',root,(0,3.524,1.01),(26,.17,2.01),light,0)
    box('skirt',root,(0,3.37,.144),(26,.146,.292),blue)
    box('rail',root,(0,3.388,2.013),(26,.172,.145),tawny)
    box('crown',root,(0,3.445,7.94),(26,.28,.181),tawny)
    # Double row of painted steel lockers.
    box('case',root,(-5.262,3.031,2.464),(9.031,1.039,4.912),blue,.09)
    box('cap',root,(-5.262,3.031,4.946),(9.122,1.125,.155),light,.032)
    for i in range(7):
        for j in range(2):
            x=-1.437-i*1.274
            z=1.338+j*2.344
            box('locker door',root,(x,2.482,z),(1.218,.139,2.276),ocean if (i+j)%2 else light,.054)
            for k in range(3):
                box('vent',root,(x,2.403,z+.822-.106*k),(.656,.039,.051),blue,.018)
            box('locker pull',root,(x+.391,2.34,z),(.083,.189,.306),ink,.038)
            box('locker card',root,(x,2.382,z+.319),(.426,.083,.183),steel,.023)
            box('label',root,(x,2.337,z+.319),(.32,.019,.107),bone,.009)
            if j==1 and i==1:
                sticker=obj('sticker',root,(x-.16,2.36,z-.29))
                sticker.rotation_euler.y=-.25
                for s in (-1,1):
                    sphere('eighth note',sticker,(s*.152,-.021,-.134),(.103,.027,.074),gold,-.41)
                    box('stem',sticker,(s*.152+.078,-.024,.043),(.042,.032,.352),gold,.013)
                box('beam',sticker,(.078,-.02,.199),(.343,.048,.084),gold,.017)
    # Classroom door, transom and glazed windows.
    box('door frame',root,(.731,3.26,2.86),(2.884,.444,5.74),wood,.066)
    box('door',root,(.731,3.008,2.781),(2.589,.152,5.557),tawny,.042)
    box('kick plate',root,(.731,2.922,.34),(2.49,.064,.493),wood,.021)
    box('window frame',root,(.731,2.914,4.126),(1.912,.13,2.091),wood,.061)
    box('safety glass',root,(.731,2.843,4.126),(1.732,.091,1.921),sea,.04)
    for k in range(2):
        box('window reflection',root,(.588+k*.34,2.79,4.123),(.163-k*.083,.023,1.92),sky,.01).rotation_euler.y=.419
    box('door handle',root,(1.762,2.753,2.304),(.15,.236,.48),blue,.067)
    box('lever',root,(1.61,2.578,2.371),(.47,.154,.102),steel,.044)
    for j in range(4):
        x=3.448+j*2.283
        box('sash frame',root,(x,3.36,4.033),(2.272,.335,3.381),tawny)
        box('blue glass',root,(x,3.195,4.033),(2.092,.104,3.185),sea)
        box('sash bar',root,(x,3.106,4.721),(2.112,.108,.122),bone)
        box('reflection',root,(x,3.115,3.597),(.289,.043,1.763),sky,.017).rotation_euler.y=.512
        box('windowsill',root,(x,3.159,2.312),(2.286,.689,.141),wood)
    # Five o'clock. The second hand just passed the hour.
    clock=obj('last bell',root,(.544,3.57,6.65))
    for r,d,m in [(.834,.232,vermilion),(.741,.248,gold),(.704,.263,bone)]:
        cyl('clock case',clock,(0,-.015,0),(0,-d,0),r,m,.021)
    for i in range(12):
        a=i*pi/6
        box('hour',clock,(.608*sin(a),-.278,.608*cos(a)),(.057,.037,.123 if i%3==0 else .089),ink,.013).rotation_euler.y=a
    for i,(a,l,w,m) in enumerate([(5*pi/6,.385,.083,ink),(0,.528,.052,ink),(.491,.541,.025,vermilion)]):
        box('hand',clock,(l*.5*sin(a),-.324-i*.034,l*.5*cos(a)),(w,.037,l),m,.01).rotation_euler.y=a
    sphere('hub',clock,(0,-.421,0),(.082,.048,.082),vermilion)
    # Large leaves and a striped ceramic pot.
    pot=obj('pothos',root,(3.189,1.663,0))
    for a,b,r,m in [(0,.114,.424,wood),(.093,.823,.463,basket),(.37,.487,.469,gold),(.781,.946,.529,basket),(.943,.962,.41,wood)]:
        cyl('planter',pot,(0,0,a),(0,0,b),r,m,.036)
    for j in range(9):
        a=j*2.399
        r=.508 if j<6 else .271
        h=1.374+.35*abs(sin(2.37*j))+.58*(j>5)
        p=Vector((r*cos(a),r*sin(a),h))
        q=Vector((0,0,.93))
        cyl('stem',pot,q,p,.026,leaf,.005)
        o=sphere('leaf',pot,p,(.191,.086,.522),bud if j%3 else leaf)
        o.rotation_mode='QUATERNION'
        o.rotation_quaternion=(p-q).to_track_quat('Z','Y')
    return root

