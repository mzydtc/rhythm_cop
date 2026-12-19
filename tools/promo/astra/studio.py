"""Render original BeatPeck characters as moving, transparent 3D plates.

Run with Blender --background --factory-startup --python studio.py -- test
or replace test with guitar, caught or bye. Paths are based on this file.
"""
import bpy
import sys
import os
from pathlib import Path
from mathutils import Vector
from math import cos, sin, pi, exp

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
WORK = ROOT / 'build' / 'astra'
WORK.mkdir(parents=True, exist_ok=True)
os.chdir(WORK)
sys.path.insert(0, str(HERE))
from robot import build_robot, _material
from guitar import build_guitarist


def look_at(o, point):
    o.rotation_euler = (Vector(point)-o.location).to_track_quat('-Z','Y').to_euler()


def light(name, pos, energy, color, size, target):
    data = bpy.data.lights.new(name, 'AREA')
    data.energy = energy
    data.color = color
    data.shape = 'DISK'
    data.size = size
    o = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(o)
    o.location = pos
    look_at(o, target)
    return o


def disc(r, height, center, material, bevel=.025):
    bpy.ops.mesh.primitive_cylinder_add(vertices=128, radius=r, depth=height, location=center)
    o = bpy.context.object
    o.data.materials.append(material)
    for p in o.data.polygons:
        p.use_smooth = len(p.vertices)==4
    if bevel:
        b=o.modifiers.new('Soft turned edge','BEVEL')
        b.width=bevel
        b.segments=3
        b.harden_normals=True
    return o


def deck(x,y,scale=1):
    # A miniature turntable. The grooves and brass index marks catch rim light.
    dark = _material('Vinyl','152537',.31,.22)
    edge = _material('Edge','283A58',.32,.48)
    stripe = _material('Rim brass','F2AB56',.28,.55)
    top = _material('Slipmat','203647',.59,.28)
    for r, h, z, m in [(1.98,.135,-.18,edge),(1.979,.035,-.103,stripe),
                        (2,.106,-.052,dark),(1.61,.007,.002,top)]:
        disc(r*scale,h*scale,(x,y,z*scale),m,min(.022,h*.25)*scale)
    for i in range(4):
        bpy.ops.mesh.primitive_torus_add(major_radius=(1.65+.085*i)*scale,
            minor_radius=.008*scale,major_segments=128,minor_segments=8, location=(x,y,.003*scale))
        bpy.context.object.data.materials.append(edge)
    return dark


def configure(preview):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc=bpy.context.scene
    sc.render.engine='CYCLES'
    p=bpy.context.preferences.addons['cycles'].preferences
    try:
        p.compute_device_type='OPTIX'
        p.refresh_devices()
        for d in p.devices:
            d.use = d.type=='OPTIX'
        if any(d.use for d in p.devices):
            sc.cycles.device='GPU'
            sc.cycles.denoiser='OPTIX'
    except (TypeError, ValueError, RuntimeError):
        pass
    sc.cycles.use_denoising=True
    sc.cycles.samples=8 if preview else 16
    sc.cycles.max_bounces=3
    sc.cycles.diffuse_bounces=2
    sc.cycles.glossy_bounces=2
    sc.cycles.use_adaptive_sampling=False
    sc.cycles.use_animated_seed=False
    sc.render.use_persistent_data=True
    sc.render.resolution_percentage=100
    sc.render.resolution_x=sc.render.resolution_y=800 if preview else 1180
    sc.render.fps=30
    sc.render.image_settings.file_format='PNG'
    sc.render.image_settings.color_mode='RGBA'
    sc.render.image_settings.compression=12
    sc.render.film_transparent=True
    sc.view_settings.view_transform='AgX'
    sc.view_settings.look='AgX - Medium High Contrast'
    sc.world=bpy.data.worlds.new('Evening')
    sc.world.use_nodes=True
    env=sc.world.node_tree.nodes.get('Background')
    env.inputs['Color'].default_value=(.40,.59,.82,1)
    env.inputs['Strength'].default_value=.42
    return sc


def scene(mode,preview=False):
    sc=configure(preview)
    guitarist=mode=='guitar'
    if guitarist:
        actor,pose=build_guitarist()
        deck(.06,.13,1.105)
        f=1.79
    else:
        actor,pose=build_robot(show_sign=mode=='caught')
        deck(0,.03,.854 if mode=='caught' else .787)
        f=1
    target=(0,0,1.23*f)
    for name,pos,power,col,size in [
        ('Warm softbox',(-3.4,-4.1,5.4),500,(1,.82,.65),3.7),
        ('Cool fill',(3.2,-2.7,3.1),190,(.42,.75,1),3.8),
        ('Sea glass',(-1.65,2.1,3.75),520,(.20,.94,1),2.8),
        ('Tangerine edge',(3.1,1.45,3.7),430,(1,.48,.25),1.85),
        ('Face light',(0,-3.95,1.99),62,(1,.90,.84),3)]:
        light(name,[f*a for a in pos],power*f*f,col,size*f,target)
    camera=bpy.data.cameras.new('Camera')
    cam=bpy.data.objects.new('Camera',camera)
    bpy.context.collection.objects.link(cam)
    sc.camera=cam
    camera.type='ORTHO'

    def at(t):
        if guitarist:
            pose(t)
            cam.location=(-1.85+.98*t,-13,5.13-.23*t)
            look_at(cam,(.20,-.36,2.19))
            camera.ortho_scale=5.96
        elif mode=='caught':
            pose(t,'caught')
            cam.location=(1.55-.39*t,-9,2.7+.17*cos(t))
            look_at(cam,(.183,0,1.152))
            camera.ortho_scale=4.08
        else:
            pose(t,'bye')
            cam.location=(-1.4+.36*t,-8.6,3.03)
            look_at(cam,(0,0,1.191))
            camera.ortho_scale=3.72
    return sc,at


def render(mode,preview):
    sc,at=scene(mode,preview)
    if preview:
        for i,t in enumerate([.15,1.13]):
            at(t)
            sc.render.filepath=str(WORK/f'look-{mode}-{i}.png')
            bpy.ops.render.render(write_still=True)
        return
    folder=WORK/mode
    folder.mkdir(exist_ok=True)
    sc.frame_start=1
    sc.frame_end=(5 if mode=='caught' else 4)*30
    def set_pose(sc, *args):
        at((sc.frame_current-1)/30)
    bpy.app.handlers.frame_change_pre.append(set_pose)
    sc.render.filepath=str(folder/'shot-')
    try:
        bpy.ops.render.render(animation=True)
    finally:
        bpy.app.handlers.frame_change_pre.remove(set_pose)


if __name__=='__main__':
    modes=sys.argv[sys.argv.index('--')+1:]
    for m in modes:
        if m=='test':
            for shot in ('guitar','caught','bye'):
                render(shot,True)
        else:
            render(m,False)
