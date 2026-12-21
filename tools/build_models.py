"""Generate Borealis demo models in Blender (headless) and export glTF 2.0.
Run:  venv311/bin/python tools/build_models.py <out_dir>
Each model: beveled hard-surface geometry, smart-UV'd, named PBR materials
(Godot picks these up; override with the shader materials in /shaders).
"""
import sys, math, os
import bpy, bmesh
from mathutils import Vector

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
os.makedirs(OUT, exist_ok=True)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def mat(name, color, rough, metal=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    return m


CONCRETE = lambda: mat("M_Concrete", (0.36, 0.37, 0.38), 0.88)
STEEL = lambda: mat("M_RustedSteel", (0.30, 0.17, 0.10), 0.55, 0.85)
COPPER = lambda: mat("M_OxidizedCopper", (0.25, 0.55, 0.45), 0.4, 1.0)
YELLOW = lambda: mat("M_SafetyYellow", (0.9, 0.62, 0.05), 0.5, 0.3)
DARK = lambda: mat("M_DarkMetal", (0.06, 0.07, 0.08), 0.35, 0.9)


def finish(obj, material, bevel=0.02, segs=3):
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.shade_smooth()
    bv = obj.modifiers.new("Bevel", "BEVEL")
    bv.width = bevel
    bv.segments = segs
    bv.limit_method = "ANGLE"
    bpy.ops.object.modifier_apply(modifier=bv.name)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.003)
    bpy.ops.object.mode_set(mode="OBJECT")
    obj.data.materials.clear()
    obj.data.materials.append(material)
    obj.select_set(False)


def box(name, size, loc=(0, 0, 0), material=None, bevel=0.02):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    o = bpy.context.object
    o.name = name
    o.scale = size
    bpy.ops.object.transform_apply(scale=True)
    finish(o, material or CONCRETE(), bevel)
    return o


def cyl(name, r, h, loc=(0, 0, 0), rot=(0, 0, 0), material=None, verts=48, bevel=0.015):
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=h, vertices=verts, location=loc, rotation=rot)
    o = bpy.context.object
    o.name = name
    finish(o, material or STEEL(), bevel)
    return o


PBR = os.environ.get("ENV_PBR", "1") != "0"
TEXDIR = os.environ.get("ENV_TEXDIR", os.path.join(OUT, "_tex"))
SCALE = int(os.environ.get("ENV_TEX_SIZE", "2048"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def join_export(name, objs, strip_back=False, tex=0):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    o = bpy.context.object
    o.name = name
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    if strip_back:
        # Wall panels are viewed only from the room side (-Y in Blender). Deleting the faces that
        # point away stops portal cameras (which sit BEHIND the wall) from seeing the slab's back.
        bm = bmesh.new()
        bm.from_mesh(o.data)
        bad = [f for f in bm.faces if f.normal.y > 0.3]
        bmesh.ops.delete(bm, geom=bad, context="FACES")
        bm.to_mesh(o.data)
        bm.free()
    if PBR and tex:
        import pbr_bake
        pbr_bake.apply([(o, min(tex, SCALE), name)], os.path.join(TEXDIR, name), pbr_bake.ENV_CFG)
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True,
                              export_apply=True, export_yup=True, export_tangents=True)
    tris = sum(len(p.vertices) - 2 for p in o.data.polygons)
    print(f"EXPORT {name}.glb  tris={tris}")


# ---------- 1. Concrete wall panel (4m x 3m, board-formed look, tie holes) ----------
reset()
parts = [box("slab", (4, 0.5, 3), (0, 0, 1.5), bevel=0.03)]
# board-form ribs
for i in range(12):
    parts.append(box(f"rib{i}", (4.0, 0.02, 0.12), (0, -0.26, 0.15 + i * 0.25), bevel=0.006))
# form-tie recesses (dark cones read as bolts/holes)
for x in (-1.5, -0.5, 0.5, 1.5):
    for z in (0.5, 1.5, 2.5):
        parts.append(cyl(f"tie{x}{z}", 0.05, 0.06, (x, -0.28, z), (math.pi / 2, 0, 0), DARK(), 16, 0.004))
join_export("concrete_wall_panel", parts, strip_back=True, tex=512)

# ---------- 2. Concrete pillar with chamfered base and cable conduit ----------
reset()
parts = [box("shaft", (0.8, 0.8, 4.0), (0, 0, 2.0), bevel=0.05),
         box("base", (1.1, 1.1, 0.35), (0, 0, 0.175), bevel=0.05),
         box("cap", (1.1, 1.1, 0.3), (0, 0, 3.85), bevel=0.05)]
for i, z in enumerate((0.6, 1.4, 2.2, 3.0)):
    parts.append(cyl(f"clamp{i}", 0.07, 0.05, (0.44, 0, z), (0, math.pi / 2, 0), STEEL(), 24, 0.005))
parts.append(cyl("conduit", 0.045, 3.5, (0.43, 0, 1.9), (0, 0, 0), COPPER(), 20, 0.004))
join_export("concrete_pillar", parts, tex=1024)

# ---------- 3. Sluice gate (steel gate in concrete frame, rack & pinion) ----------
reset()
parts = [box("jambL", (0.6, 0.8, 5.0), (-2.1, 0, 2.5), bevel=0.04),
         box("jambR", (0.6, 0.8, 5.0), (2.1, 0, 2.5), bevel=0.04),
         box("lintel", (4.8, 0.8, 0.7), (0, 0, 5.0), bevel=0.04),
         box("gate", (3.6, 0.18, 3.2), (0, 0, 3.1), STEEL(), 0.02)]
for i in range(5):
    parts.append(box(f"stiff{i}", (3.6, 0.14, 0.12), (0, -0.14, 1.8 + i * 0.7), STEEL(), 0.012))
for x in (-1.2, 1.2):
    parts.append(box(f"rack{x}", (0.12, 0.1, 2.6), (x, 0.14, 4.1), DARK(), 0.01))
parts.append(cyl("hoist", 0.35, 0.8, (0, 0, 5.75), (math.pi / 2, 0, 0), YELLOW(), 32, 0.02))
join_export("sluice_gate", parts, tex=2048)

# ---------- 4. Turbine rotor (Francis-style runner, 18 curved blades) ----------
reset()
parts = [cyl("hub", 0.55, 0.7, (0, 0, 0), (0, 0, 0), STEEL(), 64, 0.03),
         cyl("band", 1.25, 0.12, (0, 0, -0.30), (0, 0, 0), STEEL(), 96, 0.02),
         cyl("crown", 1.25, 0.12, (0, 0, 0.30), (0, 0, 0), STEEL(), 96, 0.02)]
for i in range(18):
    a = i / 18 * math.tau
    bpy.ops.mesh.primitive_cube_add(size=1, location=(math.cos(a) * 0.9, math.sin(a) * 0.9, 0))
    b = bpy.context.object
    b.scale = (0.75, 0.035, 0.55)
    b.rotation_euler = (0, 0, a + 0.55)
    bpy.ops.object.transform_apply(scale=True, rotation=False)
    # twist blade for a curved vane
    tw = b.modifiers.new("Twist", "SIMPLE_DEFORM")
    tw.deform_method = "TWIST"
    tw.angle = math.radians(35)
    tw.deform_axis = "X"
    bpy.context.view_layer.objects.active = b
    bpy.ops.object.modifier_apply(modifier=tw.name)
    finish(b, STEEL(), 0.008)
    parts.append(b)
parts.append(cyl("shaft", 0.22, 3.0, (0, 0, 1.8), (0, 0, 0), DARK(), 32, 0.01))
join_export("turbine_rotor", parts, tex=2048)

# ---------- 5. K-44 tool lives in tools/build_k44.py (detailed, animatable parts) ----------

# ---------- 6. Copper conductor panel (portal-capable surface) ----------
reset()
parts = [box("frame", (2.0, 0.12, 3.0), (0, 0, 1.5), STEEL(), 0.02),
         box("plate", (1.8, 0.04, 2.8), (0, -0.075, 1.5), COPPER(), 0.012)]
for i in range(6):
    parts.append(box(f"bus{i}", (1.7, 0.02, 0.05), (0, -0.105, 0.4 + i * 0.44), COPPER(), 0.004))
for x in (-0.85, 0.85):
    for z in (0.2, 2.8):
        parts.append(cyl(f"bolt{x}{z}", 0.04, 0.04, (x, -0.1, z), (math.pi / 2, 0, 0), DARK(), 12, 0.003))
join_export("copper_panel", parts, tex=1024)

# ---------- 7. Heliostat mirror on a mast (light routing prop) ----------
reset()
parts = [cyl("mast", 0.08, 2.4, (0, 0, 1.2), (0, 0, 0), STEEL(), 24, 0.008),
         box("base", (0.7, 0.7, 0.15), (0, 0, 0.075), CONCRETE(), 0.02),
         box("frame", (1.6, 0.06, 1.2), (0, 0, 2.5), STEEL(), 0.015),
         box("mirror", (1.48, 0.015, 1.08), (0, -0.04, 2.5), DARK(), 0.004)]
join_export("heliostat", parts, tex=1024)

print("DONE")
