"""Player body for Borealis (Blender, headless): a facility technician in an insulated hi-vis suit.

Run:  venv311/bin/python tools/build_player.py <out.glb>

Blender axes: +Y forward, +Z up. Height 1.80 m, feet at z=0. Animatable parts are separate nodes with
their origin at the joint:  Torso (root of the upper body), Head (neck), ArmL/ArmR (shoulder),
LegL/LegR (hip). The first-person camera sits at the Head's eye height.
"""
import sys, math, os
import bpy

OUT = sys.argv[1] if len(sys.argv) > 1 else "player_body.glb"
CM = 0.01
PI = math.pi
bpy.ops.wm.read_factory_settings(use_empty=True)


def M(name, color, rough, metal=0.0, emit=None, strength=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit is not None:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = strength
    return m


SUIT = M("M_Suit", (0.80, 0.26, 0.04), 0.62)
DARK = M("M_SuitDark", (0.05, 0.055, 0.06), 0.72)
STRIPE = M("M_Stripe", (0.75, 0.75, 0.68), 0.22, 0.65)
VISOR = M("M_Visor", (0.01, 0.03, 0.04), 0.05, 0.9)
RUBBER = M("M_Rubber", (0.025, 0.025, 0.028), 0.88)
LAMP = M("M_HeadLamp", (0.8, 0.9, 1.0), 0.2, 0.0, emit=(0.7, 0.85, 1.0), strength=3.0)

made = []


def c(*v):
    return tuple(x * CM for x in v)


def finish(o, mat, bevel=0.0):
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.object.shade_smooth()
    if bevel:
        bv = o.modifiers.new("Bevel", "BEVEL")
        bv.width = bevel * CM
        bv.segments = 2
        bv.limit_method = "ANGLE"
        bpy.ops.object.modifier_apply(modifier=bv.name)
    o.data.materials.clear()
    o.data.materials.append(mat)
    o.select_set(False)
    made.append(o)
    return o


def box(size, loc, mat, bevel=1.0, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=c(*loc), rotation=rot)
    o = bpy.context.object
    o.scale = c(*size)
    return finish(o, mat, bevel)


def cyl(r, length, loc, mat, rot=(0, 0, 0), r2=None, verts=20):
    if r2 is None:
        bpy.ops.mesh.primitive_cylinder_add(radius=r * CM, depth=length * CM, vertices=verts,
                                            location=c(*loc), rotation=rot)
    else:
        bpy.ops.mesh.primitive_cone_add(radius1=r * CM, radius2=r2 * CM, depth=length * CM,
                                        vertices=verts, location=c(*loc), rotation=rot)
    return finish(bpy.context.object, mat)


def sphere(r, loc, mat, scale=(1, 1, 1), segs=20):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r * CM, segments=segs, ring_count=segs // 2,
                                         location=c(*loc))
    o = bpy.context.object
    o.scale = scale
    return finish(o, mat)


def group(name, pivot):
    """Join everything made since the last group into one object with its origin at `pivot`."""
    global made
    bpy.ops.object.select_all(action="DESELECT")
    for o in made:
        o.select_set(True)
    bpy.context.view_layer.objects.active = made[0]
    bpy.ops.object.join()
    o = bpy.context.object
    o.name = name
    o.data.name = name
    bpy.context.scene.cursor.location = c(*pivot)
    bpy.ops.object.origin_set(type="ORIGIN_CURSOR")
    o.select_set(False)
    made = []
    return o


# ---------------------------------------------------------------- torso (pelvis + chest + pack)
box((38, 22, 17), (0, 0, 93), SUIT, 2.5)                 # pelvis
box((42, 24, 50), (0, 0, 126), SUIT, 3.0)                # chest
box((44, 26, 6), (0, 0, 104), DARK, 1.5)                 # belt
box((30, 4, 10), (0, 12.5, 132), DARK, 1.0)              # chest rig plate
box((43, 25, 3.2), (0, 0, 120), STRIPE, 0.4)             # reflective band
box((43, 25, 3.2), (0, 0, 129), STRIPE, 0.4)
box((30, 14, 36), (0, -19, 128), DARK, 2.0)              # battery / heat-exchange pack on the back
box((26, 3, 28), (0, -26.8, 128), SUIT, 1.0)
cyl(2.2, 22, (-10, -22, 112), DARK, rot=(0, PI / 2, 0))  # pack hose
box((10, 4, 6), (12, 12.5, 142), LAMP, 0.8)              # chest lamp
group("Torso", (0, 0, 92))

# ---------------------------------------------------------------- head (hood + visor), pivot at the neck
cyl(5.5, 7, (0, 0, 153), DARK)                           # neck ring
sphere(11.6, (0, -0.5, 164), SUIT, (0.92, 1.0, 1.05), 24)  # hood
box((17, 3.2, 8.5), (0, 9.6, 164.5), VISOR, 1.4)         # visor strip
sphere(10.4, (0, 2.2, 163.5), VISOR, (0.86, 0.35, 0.62), 16)  # curved visor lens
box((3, 3, 2.6), (7.5, 9.8, 171.5), LAMP, 0.5)           # head lamp
box((12, 2.6, 2.0), (0, 0, 175.2), STRIPE, 0.3)          # hood stripe
group("Head", (0, 0, 153))


def arm(side):
    sx = 1 if side == "R" else -1
    sh = (sx * 24, 0, 146)
    cyl(5.8, 12, (sx * 24, 0, 146), SUIT, rot=(0, PI / 2, 0))                         # shoulder cap
    cyl(5.0, 29, (sx * 24, 0, 131), SUIT)                                             # upper arm
    cyl(5.1, 3.0, (sx * 24, 0, 126), STRIPE)                                          # band
    cyl(4.3, 25, (sx * 24, 4.5, 107), SUIT, rot=(-0.22, 0, 0))                        # forearm bent a little forward
    box((8.5, 9.5, 11), (sx * 24, 7.5, 92), DARK, 2.0, rot=(-0.22, 0, 0))             # glove
    group("Arm" + side, sh)


def leg(side):
    sx = 1 if side == "R" else -1
    hip = (sx * 10, 0, 92)
    cyl(8.0, 44, (sx * 10, 0, 70), SUIT, r2=6.4)                                      # thigh
    cyl(6.6, 38, (sx * 10, 0, 29), SUIT, r2=5.8)                                      # shin
    box((12, 12, 7), (sx * 10, 0.5, 51), DARK, 2.0)                                   # knee pad
    cyl(6.7, 3.0, (sx * 10, 0, 38), STRIPE)                                           # band
    box((12, 27, 11), (sx * 10, 5.5, 5.5), RUBBER, 2.5)                               # boot
    box((12.4, 28, 2), (sx * 10, 5.5, 1.0), DARK, 0.6)                                # sole
    group("Leg" + side, hip)


arm("L")
arm("R")
leg("L")
leg("R")

# ---------------------------------------------------------------- PBR bake (set PLAYER_PBR=0 to skip)
if os.environ.get("PLAYER_PBR", "1") != "0":
    import tempfile
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import pbr_bake
    big = int(os.environ.get("PLAYER_TEX_SIZE", "512"))
    texdir = os.environ.get("PLAYER_TEXDIR") or tempfile.mkdtemp(prefix="player_tex_")
    small = max(big // 2, 128)
    parts = {o.name: o for o in bpy.data.objects if o.type == "MESH"}
    # the baker deletes the materials it merges, so every part needs its own copies
    for o in parts.values():
        for i, m in enumerate(list(o.data.materials)):
            o.data.materials[i] = m.copy()
    pbr_bake.apply([(parts["Torso"], big, "PlayerTorso"), (parts["Head"], small, "PlayerHead"),
                    (parts["ArmL"], small, "PlayerArmL"), (parts["ArmR"], small, "PlayerArmR"),
                    (parts["LegL"], small, "PlayerLegL"), (parts["LegR"], small, "PlayerLegR")],
                   texdir, cfg=pbr_bake.PLAYER_CFG)
    # the bake helper copies lose emission: restore the lamp
    for m in bpy.data.materials:
        if m.name.startswith("M_HeadLamp"):
            b = m.node_tree.nodes["Principled BSDF"].inputs
            b["Base Color"].default_value = (0.8, 0.9, 1.0, 1)
            b["Emission Color"].default_value = (0.7, 0.85, 1.0, 1)
            b["Emission Strength"].default_value = 3.0
    print("TEXDIR", texdir)

tris = 0
for o in bpy.data.objects:
    if o.type == "MESH":
        o.data.calc_loop_triangles()
        tris += len(o.data.loop_triangles)
        print(o.name, round(o.location.x, 3), round(o.location.y, 3), round(o.location.z, 3))
print("TRIANGLES", tris)
bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", use_selection=True, export_apply=True,
                          export_yup=True, export_cameras=False, export_lights=False, export_tangents=True,
                          export_image_format="JPEG", export_image_quality=88)
print("EXPORTED", OUT, os.path.getsize(OUT))
