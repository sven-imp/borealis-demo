"""Detailed K-44 "Länk" portal tool for Borealis (Blender, headless).

Run:  venv311/bin/python tools/build_k44.py <out.glb> [preview.png]

Layout (Blender axes): +Y is forward (barrel), +Z up, X right. Exported glTF is Y-up,
so the barrel points down Godot -Z (viewmodel-ready). Animatable parts are separate
nodes with their pivots at the joint:
    CoilRing (spins about barrel axis), Trigger, Needle (gauge), LampA, LampB,
    Core (glass capacitor energy rod), Muzzle (empty at the emitter tip).
Material names the Godot demo overrides:
    M_K44_Yellow -> worn-paint shader      M_Energy -> energy shader
"""
import sys, math, os
import bpy
from mathutils import Vector

OUT = sys.argv[1] if len(sys.argv) > 1 else "k44_link_tool.glb"
PREVIEW = sys.argv[2] if len(sys.argv) > 2 else None
CM = 0.01
PI = math.pi

bpy.ops.wm.read_factory_settings(use_empty=True)


# ------------------------------------------------------------------ materials
def M(name, color, rough, metal=0.0, emit=None, strength=0.0, alpha=1.0):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    if emit is not None:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = strength
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
        try:
            m.surface_render_method = "BLENDED"
        except Exception:
            pass
    return m


YELLOW = M("M_K44_Yellow", (0.88, 0.60, 0.06), 0.5, 0.2)
STEEL = M("M_K44_Steel", (0.07, 0.075, 0.085), 0.38, 0.9)
COPPER = M("M_K44_Copper", (0.72, 0.38, 0.20), 0.3, 1.0)
RUBBER = M("M_K44_Rubber", (0.02, 0.02, 0.022), 0.85, 0.0)
GLASS = M("M_K44_Glass", (0.6, 0.8, 0.9), 0.05, 0.0, alpha=0.22)
ENERGY = M("M_Energy", (0.1, 0.55, 1.0), 0.3, 0.0, emit=(0.1, 0.55, 1.0), strength=6.0)
LAMP_A = M("M_K44_LampBlue", (0.1, 0.5, 1.0), 0.2, 0.0, emit=(0.1, 0.5, 1.0), strength=4.0)
LAMP_B = M("M_K44_LampOrange", (1.0, 0.45, 0.1), 0.2, 0.0, emit=(1.0, 0.45, 0.1), strength=4.0)
DECAL = M("M_K44_Decal", (0.85, 0.80, 0.62), 0.7, 0.0)


# ------------------------------------------------------------------ helpers
def c(*v):
    return tuple(x * CM for x in v)


def _fin(o, mat, bevel=0.0, seg=2):
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    bpy.ops.object.shade_smooth()
    if bevel > 0:
        bv = o.modifiers.new("Bevel", "BEVEL")
        bv.width = bevel * CM
        bv.segments = seg
        bv.limit_method = "ANGLE"
        bpy.ops.object.modifier_apply(modifier=bv.name)
    o.data.materials.clear()
    o.data.materials.append(mat)
    o.select_set(False)
    return o


def box(name, size, loc, mat, rot=(0, 0, 0), bevel=0.0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=c(*loc), rotation=rot)
    o = bpy.context.object
    o.name = name
    o.scale = c(*size)
    return _fin(o, mat, bevel)


def cyl(name, r, length, loc, mat, axis="Y", verts=40, bevel=0.0):
    rot = {"Y": (-PI / 2, 0, 0), "X": (0, PI / 2, 0), "Z": (0, 0, 0)}[axis]
    bpy.ops.mesh.primitive_cylinder_add(radius=r * CM, depth=length * CM, vertices=verts,
                                        location=c(*loc), rotation=rot)
    o = bpy.context.object
    o.name = name
    return _fin(o, mat, bevel)


def torus(name, major, minor, loc, mat, axis="Y", maj_seg=48, min_seg=10):
    rot = {"Y": (-PI / 2, 0, 0), "X": (0, PI / 2, 0), "Z": (0, 0, 0)}[axis]
    bpy.ops.mesh.primitive_torus_add(major_radius=major * CM, minor_radius=minor * CM,
                                     major_segments=maj_seg, minor_segments=min_seg,
                                     location=c(*loc), rotation=rot)
    o = bpy.context.object
    o.name = name
    return _fin(o, mat)


def cone(name, r_back, r_front, length, loc, mat, verts=48):
    bpy.ops.mesh.primitive_cone_add(vertices=verts, radius1=r_back * CM, radius2=r_front * CM,
                                    depth=length * CM, location=c(*loc), rotation=(-PI / 2, 0, 0))
    o = bpy.context.object
    o.name = name
    return _fin(o, mat)


def cable(name, pts, r, mat):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = r * CM
    cu.bevel_resolution = 4
    cu.resolution_u = 14
    sp = cu.splines.new("BEZIER")
    sp.bezier_points.add(len(pts) - 1)
    for bp, p in zip(sp.bezier_points, pts):
        bp.co = c(*p)
        bp.handle_left_type = bp.handle_right_type = "AUTO"
    o = bpy.data.objects.new(name, cu)
    bpy.context.collection.objects.link(o)
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.convert(target="MESH")
    o = bpy.context.object
    o.name = name
    o.data.materials.clear()
    o.data.materials.append(mat)
    bpy.ops.object.shade_smooth()
    o.select_set(False)
    return o


def set_pivot(o, loc):
    bpy.context.scene.cursor.location = c(*loc)
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    bpy.ops.object.origin_set(type="ORIGIN_CURSOR")
    o.select_set(False)


def boolean_diff(a, b):
    bpy.context.view_layer.objects.active = a
    m = a.modifiers.new("Bool", "BOOLEAN")
    m.operation = "DIFFERENCE"
    m.object = b
    m.solver = "EXACT"
    bpy.ops.object.modifier_apply(modifier=m.name)
    bpy.data.objects.remove(b, do_unlink=True)


static = []  # everything that gets joined into K44_Body
S = static.append

BZ = 3.0  # barrel axis height (cm)

# ------------------------------------------------------------------ receiver & armour
S(box("receiver", (11, 26, 9), (0, 0, BZ), YELLOW, bevel=0.7))
S(box("top_plate", (8, 16, 0.8), (0, -2, 7.8), YELLOW, bevel=0.25))
for sx in (-1, 1):
    S(box("side_plate", (0.8, 12, 5), (sx * 5.8, -3, BZ), YELLOW, bevel=0.2))
    S(box("side_seam", (0.3, 0.3, 8), (sx * 5.55, 5.0, BZ), STEEL))
S(box("rear_cap", (10, 3, 8), (0, -14, BZ), YELLOW, bevel=0.5))
S(box("chin", (8, 16, 4), (0, 3, -3), YELLOW, bevel=0.5))
S(box("chin_plate", (6, 12, 0.5), (0, 3, -5.2), STEEL, bevel=0.15))
# panel seams (dark inset strips) around the receiver
for y in (-8.5, 4.5):
    S(box("seam_top", (10.4, 0.25, 0.35), (0, y, 7.4), STEEL))
for z in (0.0, 6.0):
    S(box("seam_len", (0.3, 20, 0.3), (-5.5, -1, z), STEEL))
    S(box("seam_len", (0.3, 20, 0.3), (5.5, -1, z), STEEL))
# picatinny-style slotted rail
S(box("rail_base", (4.6, 14, 0.5), (0, -2, 8.4), STEEL, bevel=0.1))
for i in range(11):
    S(box("rail_tooth", (5.2, 0.6, 0.55), (0, -7.8 + i * 1.15, 8.85), STEEL, bevel=0.08))
# rear vents
for i in range(7):
    S(box("vent", (0.45, 0.35, 5.4), (-4.2 + i * 1.4, -15.5, BZ), STEEL))
# bolts / rivets
for sy in (-1, 1):
    for i in range(7):
        for sx in (-1, 1):
            S(cyl("rivet", 0.28, 0.3, (sx * 3.7, -8.5 + i * 2.4, 8.3 + 0.0), STEEL, "Z", 10))
for sx in (-1, 1):
    for y in (-8.0, -3.0, 2.0):
        for z in (1.0, 5.0):
            S(cyl("bolt", 0.4, 0.35, (sx * 6.3, y, z), STEEL, "X", 12))

# ------------------------------------------------------------------ barrel assembly
S(cyl("barrel_core", 2.6, 28, (0, 27, BZ), STEEL, "Y", 48))
for y in (16.0, 24.0, 32.0):
    S(cyl("shroud", 3.7, 5.0, (0, y, BZ), STEEL, "Y", 56, bevel=0.25))
    S(torus("shroud_lip", 3.7, 0.25, (0, y - 2.5, BZ), STEEL, "Y", 56, 8))
    S(torus("shroud_lip", 3.7, 0.25, (0, y + 2.5, BZ), STEEL, "Y", 56, 8))
S(cyl("flange", 4.5, 1.5, (0, 38, BZ), STEEL, "Y", 56, bevel=0.2))
S(cyl("muzzle_ring", 4.9, 1.2, (0, 40.2, BZ), YELLOW, "Y", 56, bevel=0.2))
# copper windings in the two outer gaps
for gap_y in (28.0, 36.0):
    for k in range(3):
        S(torus("winding", 3.2, 0.45, (0, gap_y - 1.0 + k * 1.0, BZ), COPPER, "Y", 48, 10))
# bridge struts between shrouds (visible hardware)
for y in (20.0, 28.0):
    for ang in (0, 90, 180, 270):
        a = math.radians(ang)
        S(box("strut", (0.5, 6.5, 0.5), (math.cos(a) * 3.0, y - 0.0, BZ + math.sin(a) * 3.0), STEEL))

# hollow emitter flare (outer cone minus inner cone) + energy disc deep inside
outer = cone("flare_outer", 4.0, 7.0, 6.0, (0, 43.8, BZ), STEEL)
inner = cone("flare_inner", 3.2, 6.2, 6.2, (0, 44.0, BZ), STEEL)
boolean_diff(outer, inner)
S(outer)
for i in range(8):  # flare ribs
    a = math.radians(i * 45)
    S(cyl("flare_pin", 0.35, 1.0, (math.cos(a) * 6.6, 46.3, BZ + math.sin(a) * 6.6), STEEL, "Y", 8))
S(cyl("emitter_disc", 3.0, 0.4, (0, 42.0, BZ), ENERGY, "Y", 48))
S(torus("emitter_ring", 3.3, 0.3, (0, 42.5, BZ), COPPER, "Y", 48, 8))

# front sight with ring, rear sight with notch
S(box("front_sight_post", (0.4, 0.4, 2.0), (0, 36, BZ + 4.7), STEEL))
S(torus("front_sight_ring", 1.0, 0.18, (0, 36, BZ + 6.0), STEEL, "Y", 24, 8))
S(box("rear_sight_L", (1.3, 1.2, 1.4), (-1.1, -10.5, 9.4), STEEL, bevel=0.1))
S(box("rear_sight_R", (1.3, 1.2, 1.4), (1.1, -10.5, 9.4), STEEL, bevel=0.1))

# ------------------------------------------------------------------ glass capacitor
S(cyl("cap_glass", 1.35, 20, (-4.8, 3, 8.0), GLASS, "Y", 40))
S(cyl("cap_end_rear", 1.7, 1.6, (-4.8, -7.8, 8.0), COPPER, "Y", 32, bevel=0.15))
S(cyl("cap_end_front", 1.7, 1.6, (-4.8, 13.8, 8.0), COPPER, "Y", 32, bevel=0.15))
for y in (-2.0, 3.0, 8.0):
    S(torus("cap_clamp", 1.55, 0.25, (-4.8, y, 8.0), STEEL, "Y", 32, 8))
    S(box("cap_clamp_foot", (1.0, 1.4, 1.2), (-4.8, y, 6.6), STEEL, bevel=0.1))
core = cyl("Core", 0.7, 19, (-4.8, 3, 8.0), ENERGY, "Y", 24)

# ------------------------------------------------------------------ gauge (left side)
GC = (-6.4, -5.0, 3.5)
S(torus("gauge_bezel", 2.7, 0.4, GC, STEEL, "X", 40, 10))
S(cyl("gauge_face", 2.55, 0.25, (GC[0] + 0.1, GC[1], GC[2]), STEEL, "X", 48))
for i in range(15):
    a = math.radians(-110 + i * (220 / 14))
    y = GC[1] + 2.0 * math.sin(a)
    z = GC[2] + 2.0 * math.cos(a)
    big = (i % 7 == 0)
    S(box("tick", (0.12, 0.2, 0.7 if big else 0.4), (GC[0] - 0.12, y, z), DECAL, rot=(-a, 0, 0)))
S(cyl("gauge_hub", 0.45, 0.4, (GC[0] - 0.2, GC[1], GC[2]), STEEL, "X", 16))
needle = box("Needle", (0.1, 0.18, 1.95), (GC[0] - 0.3, GC[1], GC[2] + 0.975), LAMP_B)
set_pivot(needle, (GC[0] - 0.3, GC[1], GC[2]))

# ------------------------------------------------------------------ right side: selector, lamps, text
KY, KZ = 8.5, 1.2  # selector knob on the front half of the receiver side
S(cyl("knob_base", 1.5, 0.6, (5.8, KY, KZ), STEEL, "X", 32, bevel=0.1))
S(cyl("knob", 1.2, 0.9, (6.3, KY, KZ), STEEL, "X", 32, bevel=0.15))
for i in range(12):
    a = math.radians(i * 30)
    S(box("knob_ridge", (0.9, 0.3, 0.3), (6.3, KY + math.cos(a) * 1.25, KZ + math.sin(a) * 1.25), STEEL,
          rot=(a, 0, 0)))
S(box("knob_mark", (0.15, 0.25, 1.0), (6.78, KY, KZ + 0.6), DECAL))
lampA = cyl("LampA", 0.8, 0.5, (5.8, 8.0, 5.4), LAMP_A, "X", 24)
lampB = cyl("LampB", 0.8, 0.5, (5.8, 10.6, 5.4), LAMP_B, "X", 24)
for y in (8.0, 10.6):
    S(torus("lamp_bezel", 0.95, 0.2, (5.85, y, 5.4), STEEL, "X", 24, 8))

# engraved-look text (extruded)
def text(body, size, loc, mat):
    bpy.ops.object.text_add(location=c(*loc), rotation=(PI / 2, 0, PI / 2))
    t = bpy.context.object
    t.data.body = body
    t.data.size = size * CM
    t.data.extrude = 0.04 * CM
    t.data.align_x = "LEFT"
    bpy.ops.object.convert(target="MESH")
    t = bpy.context.object
    t.data.materials.clear()
    t.data.materials.append(mat)
    return t

# text sits on the right-hand side plate (outer face at x = 6.2)
S(text("K-44 L\u00c4NK", 1.5, (6.25, -8.4, 2.9), DECAL))
S(text("MYNDIGHET SV", 0.7, (6.25, -8.4, 1.9), DECAL))
S(text("TYP 1973", 0.7, (6.25, -8.4, 1.0), DECAL))

# hazard stripes on the rear cap
for i in range(6):
    S(box("hazard", (10.2, 0.25, 0.9), (0, -15.7, -0.2 + i * 1.5 - 1.8), STEEL if i % 2 else YELLOW))

# ------------------------------------------------------------------ grip, guard, trigger
TH = math.radians(-14)
gc = Vector(c(0, -7, -9))
d = Vector((0, -math.sin(TH), math.cos(TH)))
S(box("grip", (4.6, 5, 14), (0, -7, -9), RUBBER, rot=(TH, 0, 0), bevel=0.8))
for i in range(7):
    p = gc + d * ((-5.0 + i * 1.6) * CM)
    S(box("grip_ridge", (5.1, 5.3, 0.55), (p.x / CM, p.y / CM, p.z / CM), STEEL, rot=(TH, 0, 0), bevel=0.1))
pb = gc - d * (7.3 * CM)
S(box("grip_cap", (5.0, 5.4, 1.3), (pb.x / CM, pb.y / CM, pb.z / CM), STEEL, rot=(TH, 0, 0), bevel=0.3))
pr = gc - d * (9.2 * CM) + Vector((0, -1.0 * CM, 0))
S(torus("lanyard_ring", 1.3, 0.22, (pr.x / CM, pr.y / CM, pr.z / CM), STEEL, "X", 24, 8))
S(box("guard_bottom", (1.0, 9, 0.8), (0, -0.5, -8.6), STEEL, bevel=0.25))
S(box("guard_front", (1.0, 0.8, 4.6), (0, 3.7, -6.8), STEEL, bevel=0.25))
S(box("thumb_rest", (1.6, 3.0, 0.8), (-2.6, -4.5, -2.0), RUBBER, bevel=0.3))

trig = box("Trigger", (1.0, 1.2, 3.8), (0, 1.0, -6.9), STEEL, rot=(math.radians(10), 0, 0), bevel=0.25)
set_pivot(trig, (0, 1.0, -4.9))

# ------------------------------------------------------------------ cables
S(cable("cable_a", [(0, -14.5, 4.5), (-1, -17, 6.5), (-4, -13, 9.5), (-4.8, -9, 8.5)], 0.35, STEEL))
S(cable("cable_b", [(-4.8, 14.5, 8.2), (-5.8, 19, 8.5), (-5.2, 24, 6.0), (-3.4, 28.5, 3.6)], 0.3, STEEL))
S(cable("cable_c", [(3.5, 2, -5.0), (5.2, -1, -8.0), (2.6, -4, -10.5), (1.6, -6, -8.0)], 0.32, STEEL))
S(cable("cable_d", [(-3.0, -2, -5.0), (-4.6, -4, -8.5), (-2.0, -6.5, -10.0)], 0.28, COPPER))
for p in [(-5.8, 19, 8.5), (-5.2, 24, 6.0), (5.2, -1, -8.0)]:
    S(torus("cable_clip", 0.6, 0.15, p, COPPER, "Y", 16, 6))

# ------------------------------------------------------------------ coil ring (separate, spins)
ring = cyl("CoilRing", 4.1, 2.2, (0, 20.0, BZ), COPPER, "Y", 48, bevel=0.15)
teeth = [ring]
for i in range(12):
    a = math.radians(i * 30)
    # rotate about the barrel (Y) axis so the tooth's X width stays radial
    teeth.append(box("tooth", (1.0, 1.8, 1.4), (math.cos(a) * 4.3, 20.0, BZ + math.sin(a) * 4.3), STEEL,
                     rot=(0, -a, 0), bevel=0.15))
bpy.ops.object.select_all(action="DESELECT")
for o in teeth:
    o.select_set(True)
bpy.context.view_layer.objects.active = ring
bpy.ops.object.join()
ring = bpy.context.object
ring.name = "CoilRing"
set_pivot(ring, (0, 20.0, BZ))

# ------------------------------------------------------------------ join body, UV, muzzle, export
bpy.ops.object.select_all(action="DESELECT")
static = [o for o in static if o and o.name in bpy.data.objects]
for o in static:
    o.select_set(True)
bpy.context.view_layer.objects.active = static[0]
bpy.ops.object.join()
body = bpy.context.object
body.name = "K44_Body"
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.002)
bpy.ops.object.mode_set(mode="OBJECT")
body.select_set(False)

muzzle = bpy.data.objects.new("Muzzle", None)
bpy.context.collection.objects.link(muzzle)
muzzle.location = c(0, 46.5, BZ)

# ------------------------------------------------------------------ PBR texture bake (set K44_PBR=0 to skip)
if os.environ.get("K44_PBR", "1") != "0":
    import tempfile
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import pbr_bake
    big = int(os.environ.get("K44_TEX_SIZE", "2048"))
    texdir = os.environ.get("K44_TEXDIR") or tempfile.mkdtemp(prefix="k44_tex_")
    pbr_bake.apply([(body, big, "K44Body"), (ring, max(big // 2, 512), "K44Coil"),
                    (trig, max(big // 4, 512), "K44Trigger")], texdir)
    print("TEXDIR", texdir)

# report
tris = 0
for o in bpy.data.objects:
    if o.type == "MESH":
        o.data.calc_loop_triangles()
        tris += len(o.data.loop_triangles)
print("PARTS", [o.name for o in bpy.data.objects])
print("TRIANGLES", tris)

bpy.ops.object.select_all(action="SELECT")
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", use_selection=True, export_apply=True,
                          export_yup=True, export_cameras=False, export_lights=False, export_tangents=True)
print("EXPORTED", OUT, os.path.getsize(OUT))

# ------------------------------------------------------------------ optional Cycles preview
if PREVIEW:
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = 24
    sc.cycles.device = "CPU"
    sc.render.resolution_x = 1100
    sc.render.resolution_y = 620
    sc.render.filepath = PREVIEW
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.06, 0.08, 0.12, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.8
    for loc, e, col in [((0.9, -0.7, 0.8), 160, (1.0, 0.9, 0.8)), ((-0.9, 0.5, 0.5), 60, (0.6, 0.75, 1.0)),
                        ((0.2, 0.9, 0.4), 40, (1.0, 0.6, 0.4))]:
        ld = bpy.data.lights.new("L", "AREA")
        ld.energy = e
        ld.size = 0.6
        ld.color = col
        lo = bpy.data.objects.new("L", ld)
        bpy.context.collection.objects.link(lo)
        lo.location = loc
        d_ = Vector((0.0, 0.2, 0.03)) - lo.location
        lo.rotation_euler = d_.to_track_quat("-Z", "Y").to_euler()
    cam = bpy.data.cameras.new("C")
    cam.lens = 50
    co = bpy.data.objects.new("C", cam)
    bpy.context.collection.objects.link(co)
    sc.camera = co
    views = {  # name: (camera position, look-at)
        "right": ((0.85, -0.55, 0.30), (0.0, 0.14, 0.0)),
        "front": ((0.45, 0.95, 0.22), (0.0, 0.10, 0.03)),
        "left": ((-0.80, -0.30, 0.35), (0.0, 0.10, 0.04)),
    }
    base, ext = os.path.splitext(PREVIEW)
    for vname, (pos, tgt) in views.items():
        co.location = pos
        co.rotation_euler = (Vector(tgt) - co.location).to_track_quat("-Z", "Y").to_euler()
        sc.render.filepath = f"{base}_{vname}{ext}"
        bpy.ops.render.render(write_still=True)
        print("PREVIEW", sc.render.filepath)
