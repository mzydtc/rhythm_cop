"""BeatPeck short • a miniature rock musician’s room after midnight."""
from math import cos, exp, pi, sin

import bpy
from mathutils import Vector, Matrix


def build_bed():
    scene = bpy.context.scene
    collection = bpy.data.collections.new('Bedroom')
    scene.collection.children.link(collection)

    def material(name, color, rough=.45, metal=0, light=0):
        rgb = [int(color[j:j+2], 16) / 255 for j in (0, 2, 4)]
        rgba = tuple(v / 12.92 if v < .04045 else ((v+.055)/1.055)**2.4 for v in rgb) + (1,)
        m = bpy.data.materials.new('Room | ' + name)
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
        ob = bpy.data.objects.new('Room | '+name, data)
        collection.objects.link(ob)
        ob.parent = parent
        ob.location = loc
        if mat:
            ob.data.materials.append(mat)
        return ob

    def mesh(name, parent, loc, verts, faces, mat, smooth=False):
        me = bpy.data.meshes.new('Room | '+name)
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
        curve = bpy.data.curves.new('Room | '+name,'CURVE')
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


    root=obj('Set')
    wood=material('Walnut','70414A')
    oak=material('Maple','CB784B')
    trim=material('Skirting','566084')
    wall=material('Plaster','282B55',.9)
    panel=material('Wainscot','202748',.69)
    sky=material('Night','11225C',light=.71)
    mint=material('North star','92C5FF',light=2.1)
    ivory=material('Moon','FFF3C6',light=2.4)
    lamp=material('Shade','FFAA49',light=1.79)
    brass=material('Brass','F9B958',.38,.49)
    cord=material('Tabs','FBCC87')
    sheet=material('Percale','B2C9F2',.84)
    pillow=material('Cloud','E8E5FB',.84)
    piping=material('Hemming','7A9FD5',.78)
    ink=material('Black vinyl','171528',.34,.17)
    slate=material('Black lacquer','32334C',.25)
    blue=material('Denim','345684',.72)
    cyan=material('Chambray','498AAE',.76)
    chalk=material('Linen','99DADE',.69)
    coral=material('Concert','F34D4E',.45)
    ochre=material('Cream','FFE2AB')
    plum=material('Wine','652F54')
    upr=material('Ruby','B14058',.62)
    floor=[material('Floor '+str(i),hex,.79) for i,hex in enumerate(('594051','503749','67424B','573E50'))]
    def hoop(name,parent,x,y,z,r,thick,mat):
        pipe(name,parent,[(x+r*cos(i*pi/16),y,z+r*sin(i*pi/16)) for i in range(33)],thick,mat)
    def star(parent,x,y,z,r,mat):
        o=plate('Twinkle',parent,[(x+cos(i*pi/4)*r*(.23 if i%2 else .71),
                 z+sin(i*pi/4)*r*(.23 if i%2 else 1)) for i in range(8)],y-.01,y+.01,mat,.004)
        return o
    box('Wall',root,(0,3.708,7),(28,.216,14),wall,0)
    box('Floor',root,(0,-5.28,-.12),(28,18,.18),panel,0)
    for i in range(-11,12):
        box('Floorboard',root,(i*1.24,-5.32,-.051),(1.237,18,.102),floor[i%4],.017)
    box('Panel',root,(0,3.522,1.01),(28,.126,2.02),panel)
    for j in range(-12,13):
        box('Beading',root,(j*.981,3.435,1),(.045,.052,1.98),trim,.012)
    for z in (.118,2.02):
        box('Rail',root,(0,3.394,z),(28,.188,.158),trim,.034)
    # A deep blue casement, a lemon crescent and pinpricks of light.
    window=obj('Window',root,(3.62,3.418,4.272))
    box('Sky',window,(0,0,0),(3.923,.16,3.84),sky)
    for s in [-1,1]:
        box('Frame',window,(s*1.95,-.067,0),(.188,.31,4.064),trim,.041)
        box('Lintel',window,(0,-.077,s*1.934),(4.08,.325,.203),trim,.037)
        box('Inner',window,(s*1.817,-.123,0),(.057,.057,3.67),piping,.012)
        box('Moonlight',window,(0,-.178,s*1.801),(3.687,.061,.063),piping)
    box('Sill',window,(0,-.211,-2.022),(4.46,.624,.167),piping,.051)
    box('Mullion',window,(.32,-.161,0),(.093,.189,3.78),trim)
    box('Crosspiece',window,(0,-.167,-.299),(3.75,.175,.094),trim)
    # A crescent built out of two intersecting arcs, clear of the sash.
    moon=obj('Crescent',window,(-.671,-.121,.822))
    moon.rotation_euler.y=.346
    path=[(.555*cos(.919+i*(2*pi-1.838)/40),.555*sin(.919+i*(2*pi-1.838)/40)) for i in range(41)]
    path+=[(.448+.456*cos(4.461-i*2.64/36),.456*sin(4.461-i*2.64/36)) for i in range(1,36)]
    plate('Moon',moon,path,-.009,.009,ivory,.003)
    for j,(x,z) in enumerate([(-1.521,1.43),(-1.573,.368),(-1.26,1.63),(-.226,1.481),
            (-.642,.057),(.044,.362),(.643,1.231),(1.09,.492),(1.524,1.471),
            (.836,-.741),(-1.332,-.667),(-.49,-1.214),(.012,-.719),(1.589,-1.057)]):
        star(window,x,-.133,z,.048+.033*(j%3),mint if j%3!=2 else ivory)
    for s in [-1,1]:
        for j in range(4):
            x=s*(2.252-.17*j)
            pipe('Velvet',window,[(x,-.308,2.199,.917),(x+s*.114,-.329,.391,.781),
                    (x+s*(.27+.08*j),-.32,-.967,.51),(x+s*.356,-.342,-2.476,.799)],.211,plum if j%2 else upr)
    cyl('Rail',window,(-2.74,-.306,2.239),(2.74,-.306,2.239),.053,brass)
    # Framed pressing and a tour poster with a jagged graphic.
    lp=obj('Platinum',root,(-2.887,3.335,5.206))
    lp.rotation_euler.y=-.08
    box('Frame',lp,(0,0,0),(2.631,.202,2.965),ink,.073)
    box('Mount',lp,(0,-.103,0),(2.43,.042,2.763),plum,.021)
    box('Matte',lp,(0,-.137,0),(2.292,.046,2.599),wall,.017)
    cyl('LP',lp,(0,-.148,.138),(0,-.212,.138),1.021,ink,.019)
    for i,r in enumerate((.489,.611,.731,.835,.914,.985)):
        hoop('Groove',lp,0,-.213,.138,r,.009,slate)
    cyl('Label',lp,(0,-.207,.138),(0,-.237,.138),.38,coral)
    cyl('Spindle',lp,(0,-.233,.138),(0,-.249,.138),.04,ink)
    for i in range(3):
        pipe('Specular',lp,[(.83*cos(.533+i*.084+.033*j),-.223,.138+.83*sin(.533+i*.084+.033*j)) for j in range(3)],.018,trim)
    box('Nameplate',lp,(0,-.189,-1.091),(1.069,.086,.152),brass,.019)
    poster=obj('Tour',root,(-.146,3.385,5.757))
    poster.rotation_euler.y=.115
    box('Paper',poster,(0,0,0),(1.81,.032,2.608),upr,.014)
    cyl('Sun',poster,(0,-.023,.106),(0,-.067,.106),.699,coral)
    plate('Flash',poster,[(.12,1.074),(-.538,-.089),(-.137,-.063),(-.342,-.839),(.571,.238),(.185,.18),(.516,1.074)],-.118,-.074,cord,.012)
    for i in range(3):
        box('Print',poster,(0,-.061,-.972-.094*i),(1.48-.28*i,.014,.039),plum,.005)
    for s in [-1,1]:
        tab=box('Tape',poster,(s*.715,-.025,1.261),(.36,.035,.119),piping,.005)
        tab.rotation_euler.y=s*.369
    # Upholstered bed and a moonlit pillow.
    bed=obj('Bed',root,(-1.04,0,0))
    for s in [-1,1]:
        for y in (1.15,-3.245):
            box('Foot',bed,(s*1.818,y,.334),(.303,.649,.669),wood,.063)
    box('Frame',bed,(0,-1.083,.504),(4.12,5.051,.369),wood,.102)
    box('Mattress',bed,(0,-1.092,.871),(4.059,4.949,.532),sheet,.214)
    box('Headboard',bed,(0,1.48,2.046),(4.114,.356,3.267),wood,.161)
    box('Upholstery',bed,(0,1.272,2.331),(3.851,.225,2.333),blue,.102)
    box('Crown',bed,(0,1.48,3.688),(4.245,.534,.201),oak,.089)
    for s in [-1,1]:
        box('Post',bed,(s*1.972,1.385,2.026),(.205,.521,3.514),wood,.102)
        sphere('Finial',bed,(s*1.972,1.384,3.825),(.164,.164,.164),brass)
    cushion=obj('Bolster',bed,(0,.829,2.435))
    cushion.rotation_euler.x=-.236
    box('Pillow',cushion,(0,0,0),(3.678,.823,2.476),pillow,.405)
    for s in (-1,1):
        pipe('Pillow piping',cushion,[(s*1.827,0,-.818),(s*1.823,0,.78),(s*1.74,0,1.087),
            (s*1.453,0,1.237),(0,0,1.245)],.021,piping)
        for i in (-1,1):
            pipe('Pillow crease',cushion,[(s*1.765,-.244,i*1.048,.155),(s*1.634,-.399,i*.88),
                  (s*1.278,-.408,i*.745,.099)],.036,sheet)

    # Curved quilt. The shape key lifts the folded edge into a travelling wave.
    N,M=48,58
    def surface(i,j,lift):
        x=(i/N-.5)*4.238
        v=j/M
        y=-.578-v*3.697
        z=1.28+.519*exp(-(v/.27)**2)+.299*exp(-(.87*x)**2)
        z+=.029*cos(8.8*x+v*4)+.029*sin(9.8*y+.37*x)
        z-=max(0,abs(x)-1.868)*1.291
        if y< -3.399:
            z+=y+3.399
            y=-3.399-.26*(1-exp((y+3.399)*7))
        k=lift*exp(-((v-.13)/.256)**2)*(.844+.157*sin(2*x))
        z+=k*(1.204+.173*sin(9*v+3*x))+.085*exp(-((v-.134)/.072)**2)
        y-=k*(.329+.118*cos(14*v))
        return x,y,z
    idx=lambda i,j:j*(N+1)+i
    grid=[(i,j) for j in range(M+1) for i in range(N+1)]
    cover=mesh('Duvet',bed,(0,0,0),[surface(i,j,0) for i,j in grid],
               [(idx(i,j),idx(i,j+1),idx(i+1,j+1),idx(i+1,j)) for j in range(M) for i in range(N)],blue,True)
    for m in (cyan,chalk,piping):cover.data.materials.append(m)
    for p in cover.data.polygons:
        j,i=divmod(p.index,N)
        p.material_index=(2 if j in [0,6,8,40,43,55] else 3 if j<=5 else 1 if (i//6+j//6)%2 else 0)
    cover.shape_key_add(name='Rest')
    key=cover.shape_key_add(name='Startled')
    for co,(i,j) in zip(key.data,grid):
        co.co=surface(i,j,1)
    sub=cover.modifiers.new('Cotton','SUBSURF')
    sub.levels=sub.render_levels=1
    edge=cover.modifiers.new('Stuffing','SOLIDIFY');edge.thickness=.093
    hem=cover.modifiers.new('Piping','BEVEL');hem.width=.04;hem.segments=2
    # Little side table with speaker, two books, and amber lamp.
    table=obj('Side table',root,(1.94,1.02,0))
    box('Cupboard',table,(0,0,.739),(1.602,1.5,1.273),wood,.066)
    box('Top',table,(0,0,1.374),(1.714,1.629,.129),oak,.044)
    for z in (.491,1.023):
        box('Drawer',table,(0,-.782,z),(1.423,.139,.469),oak,.043)
        sphere('Pull',table,(0,-.885,z),(.09,.084,.087),brass)
    for i,c in enumerate((coral,blue)):
        book=obj('Book',table,(.439,-.432,1.503+.136*i))
        book.rotation_euler.z=.071-.174*i
        box('Cover',book,(0,0,0),(.601,.543,.124),c,.031)
        box('Pages',book,(0,-.016,0),(.551,.554,.077),ochre,.012)
    cyl('Foot',table,(0,0,1.434),(0,0,1.513),.279,brass,.034)
    sphere('Lamp',table,(0,0,1.71),(.239,.239,.274),upr)
    cyl('Stem',table,(0,0,1.744),(0,0,2.303),.057,brass)
    rim=lambda j,i:(.517-.229*j)*(1.0+.041*(-1)**i)
    mesh('Pleated shade',table,(0,0,0),[(rim(j,i)*cos(i*pi/32),rim(j,i)*sin(i*pi/32),2.028+.617*j)
             for j in (0,1) for i in range(64)],[(i,(i+1)%64,(i+1)%64+64,i+64) for i in range(64)],lamp)
    for j in (0,1):
        pipe('Shade hem',table,[((.517-.229*j)*cos(i*pi/16),(.517-.229*j)*sin(i*pi/16),2.028+.617*j)
            for i in range(33)],.026,brass)
    sphere('Bulb',table,(0,0,2.131),(.175,.175,.192),ivory)
    pipe('Chain',table,[(-.314,0,2.177),(-.314,0,1.737)],.011,brass)
    sphere('Pull',table,(-.314,0,1.713),(.044,.044,.064),brass)
    def set_blanket(lift=0.0):
        key.value=max(0,min(1,lift))
    return set_blanket

