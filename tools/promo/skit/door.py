"""The last knock. Standalone portrait shot rendered at 15 fps.
blender -b --factory-startup --python-exit-code 1 -P tools/promo/skit/door.py
Pass -- test to render a small contact sample instead of the production plates.
"""
import sys, os, random
from math import pi, cos, sin, exp
from pathlib import Path
from mathutils import Vector
import bpy
sys.dont_write_bytecode=True
HERE=Path(__file__).resolve().parent
STAGE=HERE.parents[2]/'build/skit'
OUT=STAGE/'door'
OUT.mkdir(exist_ok=True,parents=True)
os.chdir(STAGE)
sys.path.insert(0,str(HERE))
from kid import build_kid

test='test' in sys.argv
bpy.ops.wm.read_factory_settings(use_empty=True)
scene=bpy.context.scene
scene.render.engine='CYCLES'
scene.render.threads_mode='FIXED'
scene.render.threads=5
p=bpy.context.preferences.addons['cycles'].preferences
try:
    p.compute_device_type='OPTIX'
    p.refresh_devices()
    for d in p.devices:d.use=d.type=='OPTIX'
    if any(d.use for d in p.devices):
        scene.cycles.device='GPU'
        scene.cycles.denoiser='OPTIX'
except (ValueError,RuntimeError,TypeError):
    pass
scene.cycles.use_denoising=True
scene.cycles.samples=4 if test else 6
scene.render.use_persistent_data=True
scene.cycles.max_bounces=3
scene.cycles.diffuse_bounces=1
scene.cycles.glossy_bounces=2
scene.cycles.use_adaptive_sampling=False
scene.cycles.use_animated_seed=False
scene.render.resolution_percentage=50 if test else 100
scene.render.resolution_x=864
scene.render.resolution_y=1536
scene.render.fps=15
scene.render.image_settings.file_format='PNG'
scene.render.image_settings.color_mode='RGB'
scene.render.image_settings.compression=14
scene.view_settings.view_transform='AgX'
scene.view_settings.look='AgX - Medium High Contrast'
scene.world=bpy.data.worlds.new('Midnight')
scene.world.use_nodes=True
sky=scene.world.node_tree.nodes.get('Background')
sky.inputs['Color'].default_value=(.21,.31,.68,1)
sky.inputs['Strength'].default_value=.26
rng=random.Random(24)

def node(name,loc=(0,0,0),parent=None,data=None):
    ob=bpy.data.objects.new(name,data)
    scene.collection.objects.link(ob)
    ob.parent=parent
    ob.location=loc
    return ob

def mat(name,rgb,emit=0,metal=0,rough=.48):
    m=bpy.data.materials.new(name)
    rgb=tuple((int(rgb[j:j+2],16)/255)**2.2 for j in [0,2,4])+(1,)
    m.diffuse_color=rgb
    m.use_nodes=True
    b=m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value=rgb
    b.inputs['Roughness'].default_value=rough
    b.inputs['Metallic'].default_value=metal
    if emit:
        b.inputs['Emission Color'].default_value=rgb
        b.inputs['Emission Strength'].default_value=emit
    return m

def mesh(name,loc,vs,fs,m,p=None,bev=0):
    me=bpy.data.meshes.new(name)
    me.from_pydata(vs,[],fs)
    me.update()
    me.materials.append(m)
    ob=node(name,loc,p,me)
    if bev:
        b=ob.modifiers.new('soft edge','BEVEL')
        b.width=bev
        b.segments=3
        b.harden_normals=True
    return ob

def slab(name,loc,pts,depth,m,p=None,bev=.008):
    if sum(x*b-z*a for (x,z),(a,b) in zip(pts,pts[1:]+pts[:1]))<0:pts=pts[::-1]
    n=len(pts)
    vs=[(x,y,z) for y in (-depth*.5,depth*.5) for x,z in pts]
    fs=[tuple(range(n)),tuple(reversed(range(n,2*n)))]+[(i,i+n,(i+1)%n+n,(i+1)%n) for i in range(n)]
    return mesh(name,loc,vs,fs,m,p,bev)

def box(name,loc,dims,m,p=None,b=.018):
    x,depth,z=dims[0]/2,dims[1],dims[2]/2
    return slab(name,loc,[(-x,-z),(x,-z),(x,z),(-x,z)],depth,m,p,b)

spheres={}
def ball(name,loc,scale,m,p=None):
    if m not in spheres:
        bpy.ops.mesh.primitive_uv_sphere_add(segments=20,ring_count=12)
        o=bpy.context.object
        o.name=name
        o.parent=p
        o.location=loc
        o.data.materials.append(m)
        for f in o.data.polygons:f.use_smooth=True
        spheres[m]=o.data
    else:
        o=node(name,loc,p,spheres[m])
    o.scale=scale if isinstance(scale,tuple) else (scale,)*3
    return o

def look(o,target):
    o.rotation_euler=(Vector(target)-o.location).to_track_quat('-Z','Y').to_euler()

def light(name,loc,rgb,power,size,target=None):
    d=bpy.data.lights.new(name,'AREA' if target else 'POINT')
    d.energy=power
    d.color=rgb
    o=node(name,loc,data=d)
    if target:
        d.shape='DISK'
        d.size=size
        look(o,target)
    else:d.shadow_soft_size=size
    return o

camera=node('handheld',data=bpy.data.cameras.new('handheld'))
scene.camera=camera
camera.data.sensor_fit='VERTICAL'
camera.data.sensor_height=36
camera.data.lens=39
camera.data.clip_end=150
light('moonlight',(-2,2,6.8),(.14,.53,1),825,2.8,(.1,-.1,2.03))
light('pink bounce',(2.05,1,4.1),(.81,.23,.52),442,2.8,(0,-1,2))
light('cool interior',(-3.5,-5.4,5.7),(.42,.68,1),288,4,(0,0,2.7))
light('warm interior',(3.1,-6,4.8),(1,.65,.36),294,4,(0,-.65,1.55))
light('floor bounce',(0,-6,.8),(.44,.51,1),138,2.6,(0,-.44,2.21))
spark=light('blast',(0,-1.72,3.72),(1,.69,.28),0,.8)
navy=mat('night blue','29345B')
wall=mat('panelling','374268')
mid=mat('wainscoting','354062')
charcoal=mat('blue trim','19223F')
rose=mat('rosy doormat','BB4960')
rug=mat('gold border','E9994F')
edge=mat('walnut','5F3236')
gold=mat('brass','F8B04E',metal=.56,rough=.29)
bright=mat('lamp','FFC071',3.4)
glow=mat('warm dot','FFBF79',2.1)
white=mat('stars','A9EAFF',2.6)
cobalt=mat('sapphire','2F4EAE',.43)
wood=[mat('teak '+str(i),c) for i,c in enumerate(['AD5334','AD583A','AC5032','B35536','A74F32','AB4E36'])]
floor=[mat('floor '+str(i),c) for i,c in enumerate(['80504C','795052','73505A'])]
for i in range(18):
    box('oak boards',((i-8.5)*.643,-2.6,-.095),(.641,15,.19),rng.choice(floor),b=.012)
box('rug rim',(0,-1.46,.022),(3.96,2.3,.047),rug,b=.022)
box('rug',(0,-1.46,.047),(3.82,2.16,.024),rose,b=.01)
for x in range(-2,3):
    box('equalizer',(x*.238,-1.68,.061),(.109,.77-.192*abs(x),.013),rug,b=.005)
for s in (-1,1):
    box('wall',(s*5.915,.18,4.52),(8,.48,9.15),wall)
    box('wainscot',(s*5.915,-.115,.858),(8,.14,1.72),mid)
    for z in (.147,1.76):
        box('molding',(s*5.915,-.204,z),(8,.165,.178),navy,b=.048)
    for j in range(9):
        box('vertical panel',(s*(2.48+.578*j),-.202,.955),(.047,.052,1.46),charcoal)
    box('jamb',(s*2.042,-.051,3.202),(.331,.449,6.445),edge,b=.044)
    box('jamb rim',(s*2.166,-.271,3.176),(.119,.18,6.409),gold,b=.029)
    box('jamb foot',(s*2.052,-.158,.271),(.511,.578,.531),navy,b=.054)
    box('jamb feet brass',(s*2.052,-.158,.52),(.531,.605,.071),gold,b=.02)
    for j in [0,1]:
        box('lamp ring',(s*2.468,-.413,4.47+.57*j),(.356,.32,.082),gold,b=.033)
    box('lamp glass',(s*2.468,-.412,4.75),(.291,.26,.554),bright,b=.08)
    light('amber sconce',(s*2.44,-.67,4.724),(1,.452,.11),59,.31)
box('lintel',(0,-.11,6.408),(4.435,.496,.292),edge,b=.04)
box('cornice',(0,-.11,6.628),(4.626,.643,.144),gold,b=.038)
box('upper wall',(0,.18,8.17),(4.12,.48,3.31),wall)
# Midnight skyline beyond the landing.
box('dusk sky',(0,13.2,5),(26,.2,24),cobalt)
moon=mat('moon','B6EDFF',2.49)
ball('moon',(-2.747,11,9.12),(1.21,.32,1.21),moon)
for j in range(52):
    ball('star',(rng.uniform(-6,6),10,rng.uniform(2.5,13)),rng.uniform(.011,.047),white)
for j in range(-4,5):
    x=j*1.729
    h=rng.uniform(2.35,6.74)
    box('city',(x,7.7,h/2),(1.725,1,h),navy if j%2 else charcoal)
    for a in range(3):
        for k in range(5):
            if rng.random()<.42:box('lit window',(x+(a-1)*.414,7.177,h-.5-k*.682),(.172,.04,.286),glow if rng.random()<.52 else white,b=.014)
box('rail',(0,3.728,.824),(8,.144,.128),navy)
for j in range(-6,7):
    box('railing',(j*.586,3.738,.392),(.087,.082,.808),navy)
door=node('knock',(0,0,3.15))
pieces=[]
intact=[]
for i in range(6):
    x=(i-2.5)*.631
    s=1 if x>0 else -1
    ycut=2.3+.51*cos(i*1.76)
    intact.append(box('intact surface',(x,-.099,-.86),(.613,.012,1.757),wood[i],door,b=.004))
    boundary=[(-.3155,ycut-.132),(-.193,ycut+.22),(-.1,ycut-.128),(.096,ycut+.192),(.18,ycut-.143),(.3155,ycut+.105)]
    for top in (False,True):
        pts=boundary+[(.3155,6.296 if top else .018),(-.3155,6.296 if top else .018)]
        z=(ycut+(6.296 if top else .018))*.5
        ob=node('plank',(x,0,z-3.15),door)
        slab('split teak',(0,0,0),[(a,b-z) for a,b in pts],.193,wood[i],ob,.016)
        if top:
            box('panel lip',(0,-.118,4.47-z),(.496,.073,2.326),edge,ob,.032)
            box('panel inset',(0,-.152,4.47-z),(.411,.047,2.221),wood[i],ob,.022)
            if i==0:
                ball('latch base',(0,-.146,3.12-z),(.216,.106,.28),gold,ob)
                ball('knob',(0,-.302,3.13-z),.194,gold,ob)
            if i==3:
                ball('peephole',(-.021,-.227,4.071-z),(.12,.046,.12),gold,ob)
                ball('peephole lens',(-.021,-.268,4.071-z),(.062,.027,.062),navy,ob)
        if i==5:
            box('brass hinge',(.241,-.205,(5.413 if top else .844)-z),(.291,.148,.553),gold,ob)
        for a in (-1,1):
            ball('rivet',(a*.179,-.104,(6.011 if top else .293)-z),.041,gold,ob)
        vx=(5.8+(3.2-abs(x))*1.15+rng.random())*s
        speed=Vector((vx,-rng.uniform(3.22,8.4),rng.uniform(.6,4.34) if top else rng.uniform(-4,2)))
        pieces.append((ob,ob.location.copy(),speed,Vector((rng.uniform(-5,6),-s*rng.uniform(3.23,7),rng.uniform(-3,4)))))
dust=[]
for i in range(112):
    ang=i*2.399
    s=cos(ang)
    r=rng.uniform(.024,.099)
    if i<36:
        ob=slab('splinter',(0,0,0),[(-2*r,-.29*r),(r,-r),(3*r,0),(0,r)],r,wood[i%6] if i%3 else gold)
    elif i<56:
        ob=ball('glint',(0,0,0),(r*.4,r*.4,r*1.76),bright)
    else:
        ob=ball('dust',(0,0,0),r*.25,glow if i%2 else white)
    origin=Vector((s*rng.uniform(.1,1.46),-.35,2.84+sin(ang)*rng.uniform(.5,2.1)))
    vel=Vector((s*rng.uniform(2.6,9.38),-rng.uniform(.3,6.8),sin(ang)*rng.uniform(2.9,9.6)+1.91))
    dust.append((ob,origin,vel,ob.scale.copy(),rng.uniform(4,9),rng.uniform(.46,1.5)))
actor,pose=build_kid()

def clamp(x):
    return min(1,max(0,x))

def smooth(x):
    return clamp(x)**2*(3-2*clamp(x))

def at(t):
    d=t-1.70
    impulse=sum(exp(-10*(t-t0))*sin(42*(t-t0)) if t>=t0 else 0 for t0 in (.495,1.052))
    door.location.y=-.196*impulse
    door.rotation_euler.x=.043*impulse
    door.rotation_euler.z=.054*impulse
    for ob in intact:
        ob.scale=(1 if t<1.1 else 1e-6,)*3
    spark.data.energy=910*exp(-((d-.037)/.058)**2)
    for ob,origin,v,spin in pieces:
        a=max(0,d)
        ob.location=origin+v*a-Vector((0,0,7.9*a*a))
        ob.rotation_euler=(spin*a).to_tuple()
        ob.scale=(1 if a<.964 else 1e-6,)*3
    for ob,origin,v,sc,k,life in dust:
        a=max(0,d)
        ob.location=origin+v*a-Vector((0,0,k*a*a))
        ob.rotation_euler=(k*a,k*3.63*a,k*2.45*a)
        ob.scale=sc*(1e-6 if d<0 else max(1e-6,1-smooth((a/life-.55)*2.22)))
    walk=max(0,t-2.32)
    actor.location=(.148*sin(walk*6),1.11-1.514*smooth(d/.565)-1.763*walk, .051-.057*smooth((walk-.98)/.17)+.31*max(0,sin(pi*clamp(d/.55))))
    actor.rotation_euler.z=-.067+.126*sin(walk*4.2)
    pose(walk if walk else t,'walk' if walk else 'stare')
    camera.location=(.082*sin(t*2),-10.26+.54*smooth(t/1.7)+.89*smooth(d/.24)-.694*smooth((d-.29)/.2),2.82-.676*smooth(d/.74))
    look(camera,(0,-.44,3.14-.78*smooth(d/.8)-.221*smooth(walk)))
    camera.rotation_euler.rotate_axis('Z',.012*impulse+(.087*sin(21*d)*exp(-4.5*d) if d>=0 else 0))

def set_frame(sc,*args):
    at((sc.frame_current-1)/15)
if test:
    for i,t in enumerate((.15,1.741,1.88,2.19,2.93,3.514)):
        at(t)
        scene.render.filepath=str(STAGE/('kid-door'+str(i)+'.png'))
        bpy.ops.render.render(write_still=True)
else:
    scene.frame_start=1
    scene.frame_end=54
    scene.render.filepath=str(OUT/'shot-')
    bpy.app.handlers.frame_change_pre.append(set_frame)
    bpy.ops.render.render(animation=True)

