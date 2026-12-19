"""Three-dimensional set, camera and acting for 老师，我弹得准不准？"""
import bpy,os,sys,json
from pathlib import Path
from math import pi,sin,exp,cos
from mathutils import Vector
here=Path(__file__).resolve().parent
work=here.parents[2]/'build/skit'
os.chdir(work)
sys.path.insert(0,str(here))
sys.path.insert(1,str(here.parent/'astra'))
from studio import configure,look_at
from kid import build_kid
from metal import build_teacher
lips=json.loads((work/'lip.json').read_text())
def clamp(x): return min(1,max(0,x))
def sm(x): x=clamp(x);return x*x*(3-2*x)
def fade(x):return 1-(1-clamp(x))**3
def bell(x):return exp(-x*x)

def start(stage,test):
    night=stage in ['midnight','caller']
    s=configure(False)
    s.render.resolution_x=396 if test else 864
    s.render.resolution_y=704 if test else 1536
    s.cycles.samples=4 if test else 7
    s.cycles.max_bounces=3
    s.cycles.adaptive_threshold=.09
    s.cycles.use_adaptive_sampling=True
    s.cycles.adaptive_min_samples=2
    s.render.image_settings.color_mode='RGB'
    s.render.image_settings.compression=8
    s.render.film_transparent=False
    s.render.fps=15
    bg=s.world.node_tree.nodes.get('Background')
    bg.inputs['Strength'].default_value=.27 if night else .49
    bg.inputs['Color'].default_value=(.25,.36,.68,1) if night else (.81,.78,.88,1)
    blanket=None
    if stage=='midnight':
        from bed import build_bed
        blanket=build_bed()
    elif stage=='hall':
        from hall import build_hall
        build_hall()
    else:
        from classroom import build_classroom
        build_classroom()
    a,act=build_teacher()
    k,kid=build_kid()
    def light(name,pos,energy,color,size,kind='AREA',at=(0,0,2.9)):
        l=bpy.data.lights.new(name,type=kind)
        l.energy=energy;l.color=color
        if kind=='AREA':l.shape='DISK';l.size=size
        else:l.shadow_soft_size=size
        ob=bpy.data.objects.new(name,l)
        s.collection.objects.link(ob);ob.location=pos
        if kind=='AREA':look_at(ob,at)
        return l
    if night:
        light('Moonlight',(-4,-5,7.3),493,(.5,.67,1),4.9)
        light('Warm bounce',(4,-4,4.8),238,(1,.67,.41),4)
        light('Halo',(2,3,6),661,(.43,.66,1),3.3)
        light('Lamp',(1.9,.33,2.2),87,(1,.42,.12),.42,'POINT')
        light('Eye light',(-.3,-5.8,3.8),100,(.78,.83,1),2.4)
    else:
        light('Daylight',(-4,-5,7.9),920,(1,.78,.60),5.6)
        light('Blue sky',(5,-3.8,5.2),470,(.55,.78,1),4.1)
        light('Window',(-3.4,2.7,6),688,(1,.72,.39),2.75)
        light('Backlight',(3.6,2.9,5.6),560,(.42,.86,1),2.6)
        light('Ceiling',(0,-.4,8.8),180,(.85,1,1),3.6,at=(0,3,4))
    frenzy=light('Rage',(0.6,-1.3,1.7),0,(1,.11,.038),1.5,'POINT')
    bpy.ops.object.camera_add(location=(0,-13,4.3))
    cam=s.camera=bpy.context.object
    cam.data.type='PERSP';cam.data.sensor_fit='VERTICAL';cam.data.sensor_height=36
    cam.data.dof.use_dof=True;cam.data.dof.aperture_fstop=2.5
    # A mint handset tumbles between the actor rigs.
    bpy.ops.object.empty_add(type='PLAIN_AXES')
    prop=bpy.context.object
    from robot import _material
    for j,(p,sz,c) in enumerate([((0,0,0),(.50,.106,.88),'61E6C4'),((0,-.054,0),(.454,.024,.811),'101A30'),((0,.056,0),(.454,.027,.809),'172437'),((-.137,.077,.29),(.123,.035,.132),'080F1A')]+[((i*.069,-.073,0),(.046,.017,h),'61E6C4') for i,h in enumerate((.107,.23,.335,.187,.072),-2)]+[((i*.069,.074,0),(.042,.016,h),'61E6C4') for i,h in enumerate((.11,.26,.18),-1)]):
        bpy.ops.mesh.primitive_cube_add(size=1)
        ob=bpy.context.object;ob.parent=prop;ob.location=p;ob.dimensions=sz
        bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
        ob.data.materials.append(_material('Toss '+str(j),c,.37,.14))
        b=ob.modifiers.new('Round','BEVEL');b.width=.05 if not j else .009;b.segments=3

    def camera(x,y,z,span,yaw=0,pitch=.115,roll=0,dist=13,dof=2.9):
        target=Vector((x,y,z))
        cam.location=target+dist*Vector((sin(yaw)*cos(pitch),-cos(yaw)*cos(pitch),sin(pitch)))
        look_at(cam,target)
        cam.rotation_euler.rotate_axis('Z',roll)
        cam.data.lens=36*dist/span
        cam.data.dof.focus_distance=dist-.28
        cam.data.dof.aperture_fstop=dof
    def frame(f):
        t=f/15
        def talk(who):return lips[who][min(f,629)]
        def coach(time,mode,x=-1.0,y=0,z=-.65,turn=.0,lean=0):
            a.location=(x,y,z)
            a.rotation_euler=(lean,0,turn)
            act(time,mode,talk('coach'))
        def pupil(time,mode,x=1.3,y=-.85,z=0,turn=-.18):
            k.location=(x,y,z)
            k.rotation_euler=(0,0,turn)
            kid(time,mode,talk('kid'))
        prop.scale=(.0001,)*3
        frenzy.energy=0
        a.location=(60,0,0);k.location=(-60,0,0)
        if stage=='class':
            coach(t,'cool',-1.22,0,0,.29-.11*sm((t-3.55)/.8),.048)
            pupil(t if t<1.05 else t-1.05,'play' if t<1.05 else 'ask',1.43)
            if t<1.08:
                q=sm(t/.91)
                camera(.10+.04*q,-.43,2.63,11.28-1.21*q,-.097+.129*q,.147,.035-.035*q)
            elif t<3.78:
                d=t-1.08
                camera(1.43,-1.05,2.07,5.57-.73*fade(d/.53)-.53*sm(d/2.6),-.19+.145*d/2.6,.033,.044*sm(d/1.5),9.8)
            else:
                q=sm((t-3.8)/2.2)
                camera(-1.17,-.03,3.50,6.89-.67*q,.244-.099*q,.062,-.038*q)
        elif stage=='hall':
            d=t-6;q=sm(d/1.38)
            u=sm((d-.61)/.75)
            coach(d,'tired',-1.14,.1,0,-.84+1.19*u,.025)
            pupil(d if d<1.32 else d-1.32,'walk' if d<1.32 else 'ask',3.62-2.25*q,.21-1.18*q,0,-.94+.72*sm((d-.92)/.45))
            if d<2.08:
                camera(-.03+.21*q,-.46,2.72,11.12-.92*q,.221-.21*q,.114,-.02)
            elif d<3.47:
                camera(1.18,-.81,2.11,4.74-.61*fade((d-2.08)/1.11),-.24,.052,.085,10)
            else:
                w=sm((d-4.09)/1.58)
                camera(-1.08,-.26,3.28+.54*w,6.77-2.29*w,.405-.32*w,.072,-.068*w,11)
        elif stage=='caller':
            pupil(t-12,'phone',1,-.4,0,-.12)
            camera(.77,-.66,2.14,5.38-.36*sm((t-12)/4),-.12,.065,.0,10)
        else:
            blanket(0)
            if t<18.5:
                d=t-12;coach(d,'phone',turn=.11+.1*sin(d*2))
                if d<4:
                    camera(-.64,-.3,3.22,8.0-1.72*fade(d/1.32),.16-.052*d,.05,.025*sin(5*d))
                else:
                    camera(-.66,-.25,3.38,6.36-1.45*sm((d-4)/2),-.05,.021,-.062+.039*cos(9*d))
                    frenzy.energy=39*talk('coach')
            elif t<21:
                d=t-18.5
                coach(d,'sleep',turn=-.043,lean=-.06)
                blanket(.124+.115*sin(5*d))
                camera(.016-.31*sm(d/2.32),0,3.19,11.51-2.12*sm(d/2.45),.1-.09*d/2.45,.134)
            elif t<28.86:
                d=t-24.4
                q=sm(d/1.08);alarm=26.29
                if t<alarm:
                    coach(t-18.5,'sleep',turn=-.043,lean=-.059)
                    blanket(.114+.09*sin(5*d))
                else:
                    u=t-alarm;coach(u,'shock',turn=.385*fade(u/.38))
                    blanket(.91*bell((u-.22)/.181)+.38*bell((u-.52)/.131))
                pupil(d if d<1.08 else d-1.08,'walk' if d<1.08 else 'ask',4.22-2.46*q,-.63-.67*q,0,-1.12+.74*sm((d-.72)/.45))
                if t<26.51:
                    camera(.28-.03*q,-.42,2.57,11.59-2.45*sm(d/2.28),.119-.19*q,.13,-.025*q)
                elif t<27.72:
                    camera(1.447,-1.3,2.37,4.88-1.29*sm((t-26.5)/1.2),-.293,.029,.099,9.5)
                else:
                    camera(.095,-.75,2.78,8.66-.60*sm((t-27.72)/1.16),-.17,.077,.053)
            elif t<32.11 or t>=39.73:
                fin=t>=39.73
                u=t-(39.73 if fin else 28.86)
                coach(u,'rage',turn=.098+.102*sin(18*u))
                blanket(.45+.28*sin(14*u))
                frenzy.energy=105+66*abs(sin(u*14))
                pulse=bell((u-.16)/.121)
                close=sm((u-.33)/1.04)
                span=(7.74-3.63*close if fin else 8.29-2.02*close+1.61*sm((u-2.0)/.23))-.42*pulse
                camera(-1+.052*sin(u*34),-.45,3.18+.38*close,span,.135*cos(u*4),-.059,.062*sin(13*u),10)
            elif t<34.25:
                u=t-32.13
                coach(max(0,u),'throw',turn=0)
                pupil(max(0,t-33.4)+.0001,'catch' if t>=33.4 else 'stare',3.15,-1.48,0,0)
                blanket(.23+.211*sin(u*9))
                q=clamp((u-.8)/.87)
                if .8<=u and t<33.8:
                    prop.location=Vector((1.886,-.591,3.004)).lerp(Vector((2.15,-2.38,2.12)),q)+Vector((sin(q*pi)*.36,-3.85*sin(q*pi),1.44*sin(q*pi)))
                    prop.rotation_euler=(.22*sin(pi*q),.512*(1-q)+pi*2*q,-.073+pi*q)
                    prop.scale=(1-.24*q+.45*sin(q*pi),)*3
                v=sm((u-.48)/.93)
                camera(-.12+2.78*v,-.59-.74*v,3.0-.81*v+.46*sin(q*pi),8.51-2.83*v,-.104+.12*v,.042,-.075*sin(q*pi),12,dof=6)
            else:
                d=t-36.89
                coach(d,'peace',turn=-.052)
                pupil(1.2+d,'catch',1.79,-1.26,0,-.22-.16*sm((d-1.64)/.38))
                if d<1.73:
                    camera(.102,-.72,2.74,9.43-.53*sm(d/1.5),-.085,.104)
                else:
                    camera(1.72,-1.6,2.35,4.88-1.37*fade((d-1.73)/1.13),-.16,.054,.092,10)
    def poster():
        # Stage a close two-shot with an unobstructed guitar for the key art.
        a.location=(-.82,.03,-.53);a.rotation_euler=(.0,-.048,.19)
        act(.14,'rage',1)
        k.location=(1.09,-2.54,.19);k.rotation_euler=(0,-.044,-.09)
        kid(1.31,'ask',.14)
        blanket(.36)
        frenzy.energy=90
        camera(-.065,-1,2.93,9.39,-.043,.119,.023,13,dof=8.5)
    return s,frame,poster

renders={'class':[(0,90)],'hall':[(90,180)],'caller':[(192,240)],'midnight':[(180,312),(366,514),(553,630)]}
checks={'class':[.2,2.6,5.3],'hall':[7.8,8.9,11.6],'caller':[14.26],'midnight':[12.3,15.1,16.88,19.9,25.65,26.47,27.4,28.27,29.68,30.72,32.35,32.92,33.3,33.83,34.12,37.92,39.42,40.77]}
def run(stage,test):
    sc,at,poster=start(stage,test)
    if 'poster' in sys.argv:
        poster()
        sc.render.resolution_x=1080
        sc.render.resolution_y=1920
        sc.cycles.samples=22
        sc.render.filepath=str(work/'poster.png')
        bpy.ops.render.render(write_still=True)
        return
    target=work/('call' if stage=='caller' else 'film')
    target.mkdir(exist_ok=True)
    if test:
        for t in checks[stage]:
            at(round(t*15))
            sc.render.filepath=str(work/('prev-%05.2f.png'%t))
            bpy.ops.render.render(write_still=True)
    else:
        def setframe(sc,*args):
            at(sc.frame_current-1)
        bpy.app.handlers.frame_change_pre.append(setframe)
        sc.render.filepath=str(target/'shot-')
        try:
            for l,r in renders[stage]:
                sc.frame_start=l+1;sc.frame_end=r
                bpy.ops.render.render(animation=True)
        finally:bpy.app.handlers.frame_change_pre.remove(setframe)
if __name__=='__main__':
    args=sys.argv[sys.argv.index('--')+1:]
    for st in (args[1:] or renders):
        run(st,args[0]=='test')

