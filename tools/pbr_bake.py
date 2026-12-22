"""PBR texture baking for the K-44 (runs inside Blender, headless; called by build_k44.py).

For each target object:
  1. re-pack its UVs with uniform texel density
  2. bake three helper masks with Cycles: material ID, ambient occlusion, edge/bevel mask
  3. compose full PBR maps in numpy from those masks (paint chips, scratches, grime, rust,
     copper patina, rubber grain) -> albedo (sRGB), ORM (R=occlusion, G=roughness, B=metallic),
     tangent-space normal (OpenGL / +Y up, as glTF and Godot expect)
  4. build a glTF-exportable Principled material from them and swap it onto the object
Glass and the energy emitter keep their own materials.
"""
import os
import numpy as np
import bpy

ID_ORDER = ["M_K44_Yellow", "M_K44_Steel", "M_K44_Copper", "M_K44_Rubber", "M_K44_Decal",
            "M_K44_Glass", "M_Energy"]
PASSTHROUGH = ["M_K44_Glass", "M_Energy"]


# ------------------------------------------------------------------ numpy helpers
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def vnoise(h, w, cy, cx, rng):
    """Bilinear value noise with cy x cx cells over the image."""
    grid = rng.random((cy + 2, cx + 2), dtype=np.float32)
    ys = np.linspace(0, cy, h, endpoint=False, dtype=np.float32)
    xs = np.linspace(0, cx, w, endpoint=False, dtype=np.float32)
    y0 = ys.astype(np.int32)
    x0 = xs.astype(np.int32)
    fy = ys - y0
    fx = xs - x0
    fy = fy * fy * (3 - 2 * fy)
    fx = fx * fx * (3 - 2 * fx)
    r0 = grid[y0]
    r1 = grid[y0 + 1]
    a = r0[:, x0] * (1 - fx)[None, :] + r0[:, x0 + 1] * fx[None, :]
    b = r1[:, x0] * (1 - fx)[None, :] + r1[:, x0 + 1] * fx[None, :]
    return a * (1 - fy)[:, None] + b * fy[:, None]


def fbm(h, w, cells, octaves, rng):
    out = np.zeros((h, w), np.float32)
    amp, tot, c = 0.5, 0.0, cells
    for _ in range(octaves):
        out += amp * vnoise(h, w, int(c), int(c), rng)
        tot += amp
        amp *= 0.5
        c *= 2
    return out / tot


def scratches(h, w, rng):
    """Long thin curves = contour lines of strongly stretched noise, in two directions, gated to patches."""
    m = np.zeros((h, w), np.float32)
    for cy, cx in ((max(h // 8, 4), 5), (5, max(w // 8, 4))):
        n = vnoise(h, w, cy, cx, rng)
        line = 1.0 - smooth(0.0, 0.05, np.abs(n - 0.5))
        gate = smooth(0.55, 0.75, fbm(h, w, 4, 3, rng))
        m = np.maximum(m, line * gate)
    return m


def blur3(a):
    return (a * 2 + np.roll(a, 1, 0) + np.roll(a, -1, 0) + np.roll(a, 1, 1) + np.roll(a, -1, 1)) / 6.0


def to_srgb(c):
    c = np.clip(c, 0.0, 1.0)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


# ------------------------------------------------------------------ PBR composition
def compose(idx, ao, edge, seed=7):
    h, w = idx.shape
    rng = np.random.default_rng(seed)
    nA = fbm(h, w, 18, 5, rng)
    nB = fbm(h, w, 90, 3, rng)
    nC = fbm(h, w, 6, 4, rng)
    nF = fbm(h, w, 420, 2, rng)
    scr = scratches(h, w, rng)
    e = np.clip(edge, 0.0, 1.0)
    cav = np.clip(1.0 - ao, 0.0, 1.0)
    dirt = np.clip(cav * 1.6 * (0.35 + 0.65 * nB) + 0.25 * nC * cav, 0.0, 1.0)

    alb = np.full((h, w, 3), 0.3, np.float32)
    rough = np.full((h, w), 0.6, np.float32)
    metal = np.zeros((h, w), np.float32)
    height = np.zeros((h, w), np.float32)

    def col(c):
        return np.asarray(c, np.float32)[None, :]

    # 0: worn yellow paint over bare steel
    s = idx == 0
    if s.any():
        A, B, C, F = nA[s], nB[s], nC[s], nF[s]
        E, V, D, S = e[s], cav[s], dirt[s], scr[s]
        wear = 0.45 * A + 0.15 * B + 0.9 * E + 0.25 * V
        chip = smooth(0.72, 0.80, wear + 0.3 * smooth(0.62, 0.75, A))
        bare = np.maximum(chip, S * 0.85)
        paint = col((0.88, 0.60, 0.06)) * (1 - 0.55 * D)[:, None] * (0.9 + 0.2 * A)[:, None]
        steel = col((0.40, 0.40, 0.42)) * (0.75 + 0.5 * B)[:, None]
        rust = (smooth(0.6, 0.8, C * 0.8 + V * 0.5) * chip * 0.5)[:, None]
        steel = steel * (1 - rust) + col((0.30, 0.15, 0.07)) * rust
        alb[s] = paint * (1 - bare)[:, None] + steel * bare[:, None]
        rough[s] = (0.42 + 0.2 * B + 0.3 * D) * (1 - bare) + (0.35 + 0.25 * B) * bare
        metal[s] = bare
        height[s] = -0.6 * chip - 0.25 * S * (1 - chip) + 0.03 * (F - 0.5) * (1 - bare)

    # 1: dark gun-metal: polished edges, scratches, rust in cavities
    s = idx == 1
    if s.any():
        A, B, F = nA[s], nB[s], nF[s]
        E, V, S = e[s], cav[s], scr[s]
        base = col((0.09, 0.095, 0.105)) * (0.8 + 0.4 * B)[:, None]
        polish = smooth(0.1, 0.6, E) * 0.9
        light = np.maximum(polish, S * 0.6)[:, None]
        a = base * (1 - light) + col((0.55, 0.55, 0.57)) * light
        rust = smooth(0.62, 0.80, A * 0.7 + V * 0.4) * 0.6
        a = a * (1 - rust[:, None]) + col((0.30, 0.15, 0.07)) * rust[:, None]
        alb[s] = a
        metal[s] = 1 - 0.7 * rust
        rough[s] = 0.38 + 0.3 * rust + 0.15 * B - 0.1 * polish
        height[s] = -0.2 * S + 0.02 * (F - 0.5)

    # 2: copper windings: bright edges, green patina in cavities
    s = idx == 2
    if s.any():
        A, B, F = nA[s], nB[s], nF[s]
        E, V = e[s], cav[s]
        pat = smooth(0.5, 0.8, V * 0.9 + A * 0.5 - E * 0.5)
        base = col((0.72, 0.38, 0.20)) * (0.85 + 0.3 * B)[:, None] * (1 + 0.3 * E)[:, None]
        alb[s] = base * (1 - pat)[:, None] + col((0.16, 0.45, 0.36)) * pat[:, None]
        metal[s] = 1 - 0.8 * pat
        rough[s] = 0.3 + 0.4 * pat + 0.1 * B
        height[s] = 0.05 * pat * (F - 0.5)

    # 3: rubber grip: pebbled, matte, edges slightly worn
    s = idx == 3
    if s.any():
        B, F, E = nB[s], nF[s], e[s]
        alb[s] = col((0.025, 0.025, 0.027)) * (0.7 + 0.6 * B)[:, None] + col((0.04, 0.04, 0.04)) * E[:, None]
        rough[s] = 0.85 - 0.15 * E
        height[s] = 0.25 * (F - 0.5) + 0.1 * (B - 0.5)

    # 4: cream decal / lettering
    s = idx == 4
    if s.any():
        D, S = dirt[s], scr[s]
        alb[s] = col((0.85, 0.80, 0.62)) * (1 - 0.5 * D)[:, None] * (1 - 0.5 * S)[:, None]
        rough[s] = 0.7
        height[s] = 0.05

    # 5: rusted steel: dull steel under broad rust blotches, bright worn edges and scratches
    s = idx == 5
    if s.any():
        A, B, C, F = nA[s], nB[s], nC[s], nF[s]
        E, V, S = e[s], cav[s], scr[s]
        rust = smooth(0.42, 0.68, 0.7 * A + 0.45 * V + 0.35 * C - 0.5 * E) * (1 - 0.7 * S)
        steel = col((0.21, 0.21, 0.23)) * (0.75 + 0.5 * B)[:, None]
        steel = steel * (1 - 0.6 * smooth(0.1, 0.6, E))[:, None] + col((0.45, 0.45, 0.47)) * (0.6 * smooth(0.1, 0.6, E))[:, None]
        rc = col((0.36, 0.17, 0.07)) * (1 - C)[:, None] + col((0.21, 0.10, 0.05)) * C[:, None]
        alb[s] = steel * (1 - rust)[:, None] + rc * (0.8 + 0.4 * B)[:, None] * rust[:, None]
        metal[s] = 1 - 0.85 * rust
        rough[s] = 0.42 + 0.45 * rust + 0.1 * B
        height[s] = 0.35 * (F - 0.5) * rust - 0.15 * S + 0.05 * (B - 0.5)

    # 6: raw concrete (normally replaced in-engine by the snow/frost shader)
    s = idx == 6
    if s.any():
        B, F = nB[s], nF[s]
        alb[s] = col((0.36, 0.37, 0.38)) * (0.8 + 0.4 * B)[:, None]
        rough[s] = 0.9
        height[s] = 0.2 * (F - 0.5)

    # 7: oxidized copper: dark copper showing through, verdigris over most of it
    s = idx == 7
    if s.any():
        A, B, C, F = nA[s], nB[s], nC[s], nF[s]
        E, V = e[s], cav[s]
        pat = smooth(0.25, 0.55, 0.55 * V + 0.7 * A + 0.2 * C - 0.6 * E)
        base = col((0.55, 0.30, 0.16)) * (0.8 + 0.4 * B)[:, None]
        green = col((0.16, 0.52, 0.42)) * (0.8 + 0.4 * B)[:, None] + col((0.05, 0.08, 0.06)) * C[:, None]
        alb[s] = base * (1 - pat)[:, None] + green * pat[:, None]
        metal[s] = 1 - 0.85 * pat
        rough[s] = 0.32 + 0.5 * pat + 0.1 * B
        height[s] = 0.25 * pat * (F - 0.5) + 0.08 * (B - 0.5)

    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)

    # 8: insulated suit fabric (quilted twill with a rip-stop grid, faded at the seams, dirty in folds)
    s = idx == 8
    if s.any():
        A, B, C, F = nA[s], nB[s], nC[s], nF[s]
        E, V, D = e[s], cav[s], dirt[s]
        twill = (((xx[s] + yy[s]) // 2) % 2).astype(np.float32)
        grid = ((xx[s] % 16 < 1.0) | (yy[s] % 16 < 1.0)).astype(np.float32)
        fade = smooth(0.2, 0.7, E) * 0.45 + 0.25 * smooth(0.55, 0.8, A)
        base = col((0.80, 0.26, 0.04)) * (0.85 + 0.3 * B)[:, None]
        pale = col((0.90, 0.50, 0.22))
        a = base * (1 - fade)[:, None] + pale * fade[:, None]
        a = a * (1 - 0.7 * D)[:, None] * (0.94 + 0.06 * twill)[:, None] * (1 - 0.12 * grid)[:, None]
        oil = smooth(0.62, 0.78, C * 0.8 + V * 0.4)[:, None]
        alb[s] = a * (1 - 0.55 * oil) + col((0.05, 0.035, 0.02)) * 0.55 * oil
        rough[s] = np.clip(0.78 + 0.12 * twill - 0.15 * oil[:, 0] + 0.08 * B, 0.0, 1.0)
        height[s] = 0.10 * twill + 0.25 * grid + 0.25 * (F - 0.5) + 0.4 * (B - 0.5) * V

    # 9: dark webbing / pads: coarse weave, matte, edge fray
    s = idx == 9
    if s.any():
        B, F, E, D = nB[s], nF[s], e[s], dirt[s]
        weave = (((xx[s] // 2) + (yy[s] // 2)) % 2).astype(np.float32)
        alb[s] = col((0.05, 0.055, 0.06)) * (0.7 + 0.6 * B)[:, None] * (0.9 + 0.2 * weave)[:, None] \
            + col((0.06, 0.06, 0.06)) * (E * 0.8 + D * 0.4)[:, None]
        rough[s] = 0.88 - 0.1 * E
        height[s] = 0.3 * weave + 0.2 * (F - 0.5)

    # 10: retroreflective tape: bead texture, metallic-ish, scuffed and dirty
    s = idx == 10
    if s.any():
        A, B, F, D, S = nA[s], nB[s], nF[s], dirt[s], scr[s]
        beads = np.clip((F - 0.5) * 4.0 + 0.5, 0.0, 1.0)
        a = col((0.72, 0.72, 0.68)) * (0.8 + 0.4 * beads)[:, None]
        a = a * (1 - 0.6 * D)[:, None] * (1 - 0.35 * S)[:, None]
        alb[s] = a
        metal[s] = 0.55 * (1 - 0.6 * D)
        rough[s] = 0.28 + 0.35 * beads + 0.3 * D
        height[s] = 0.12 * (beads - 0.5)

    # 11: visor: near-black glossy glass, fine scratches roughen it
    s = idx == 11
    if s.any():
        B, S, D = nB[s], scr[s], dirt[s]
        alb[s] = col((0.012, 0.028, 0.035)) * (0.8 + 0.4 * B)[:, None] + col((0.05, 0.06, 0.06)) * (S * 0.6)[:, None]
        metal[s] = 0.85
        rough[s] = 0.06 + 0.45 * S + 0.25 * D
        height[s] = -0.1 * S

    return alb, rough, metal, blur3(height)


def normal_from_height(height, strength=4.0):
    gy, gx = np.gradient(height)  # axis 0 = V (up in image space), axis 1 = U
    nx = -gx * strength
    ny = -gy * strength
    nz = np.ones_like(nx)
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    return np.stack([nx * inv, ny * inv, nz * inv], axis=-1) * 0.5 + 0.5


# ------------------------------------------------------------------ Blender helpers
def _new_float_image(name, size):
    img = bpy.data.images.new(name, size, size, alpha=False, float_buffer=True)
    img.generated_color = (0.0, 0.0, 0.0, 1.0)
    img.colorspace_settings.name = "Non-Color"
    return img


def _read(img):
    h, w = img.size[1], img.size[0]
    a = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(a)
    return a.reshape(h, w, 4)


def _emit_mat(name, img, color=None, build=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    if build is not None:
        build(nt, em)
    else:
        em.inputs["Color"].default_value = (*color, 1.0)
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.nodes.active = tex  # the bake writes into the active image node
    return m


def _build_edge(nt, em):
    """Edge mask: Cycles' Bevel node blends normals across nearby sharp edges (radius 4 mm); compared with
    the true face normal this is ~0 on flat faces and gently curved surfaces, and large only near real edges."""
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    bev = nt.nodes.new("ShaderNodeBevel")
    bev.samples = 16
    bev.inputs["Radius"].default_value = 0.004
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(bev.outputs["Normal"], dot.inputs[0])
    nt.links.new(geo.outputs["True Normal"], dot.inputs[1])
    sub = nt.nodes.new("ShaderNodeMath")
    sub.operation = "SUBTRACT"
    sub.inputs[0].default_value = 1.0
    nt.links.new(dot.outputs["Value"], sub.inputs[1])
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.inputs[1].default_value = 25.0
    mul.use_clamp = True
    nt.links.new(sub.outputs["Value"], mul.inputs[0])
    nt.links.new(mul.outputs["Value"], em.inputs["Color"])


def _select_only(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def _repack_uvs(obj):
    _select_only(obj)
    try:
        bpy.context.scene.tool_settings.use_uv_select_sync = True
    except Exception:
        pass
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    try:
        bpy.ops.uv.select_all(action="SELECT")
    except Exception:
        pass
    try:
        bpy.ops.uv.average_islands_scale()
        bpy.ops.uv.pack_islands(rotate=False, margin=0.004)
    except Exception as ex:
        print("UV repack skipped:", ex)
    bpy.ops.object.mode_set(mode="OBJECT")


def _bake(obj, bake_type, mats, samples):
    for slot, m in zip(obj.material_slots, mats):
        slot.material = m
    _select_only(obj)
    sc = bpy.context.scene
    sc.cycles.samples = samples
    sc.render.bake.margin = 12
    sc.render.bake.margin_type = "EXTEND"
    bpy.ops.object.bake(type=bake_type)


def _occlusion_group():
    g = bpy.data.node_groups.get("glTF Material Output")
    if g is None:
        g = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
        g.interface.new_socket("Occlusion", in_out="INPUT", socket_type="NodeSocketFloat")
    return g


def _png(name, rgb, texdir, colorspace):
    h, w = rgb.shape[:2]
    img = bpy.data.images.new(name, w, h, alpha=False, float_buffer=False)
    img.colorspace_settings.name = colorspace
    buf = np.ones((h, w, 4), np.float32)
    buf[..., :3] = rgb
    img.pixels.foreach_set(buf.ravel())
    img.filepath_raw = os.path.join(texdir, name + ".png")
    img.file_format = "PNG"
    img.save()
    return img


def _pbr_material(tag, alb_img, orm_img, nrm_img):
    m = bpy.data.materials.new(f"M_{tag}_PBR")
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    ta = nt.nodes.new("ShaderNodeTexImage")
    ta.image = alb_img
    nt.links.new(ta.outputs["Color"], bsdf.inputs["Base Color"])
    to = nt.nodes.new("ShaderNodeTexImage")
    to.image = orm_img
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(to.outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
    grp = nt.nodes.new("ShaderNodeGroup")
    grp.node_tree = _occlusion_group()
    nt.links.new(sep.outputs["Red"], grp.inputs["Occlusion"])
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = nrm_img
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    return m


# ------------------------------------------------------------------ per-object pipeline
ENV_CFG = dict(
    id_order=["M_SafetyYellow", "M_DarkMetal", "M_OxidizedCopper", "M_RustedSteel", "M_Concrete"],
    classes=[0, 1, 7, 5, 6],
    passthrough=[],
    skip=["M_Concrete"],  # keeps the in-engine snow/frost shader, so it is not baked
)


PLAYER_CFG = dict(
    id_order=["M_Suit", "M_SuitDark", "M_Stripe", "M_Visor", "M_Rubber"],
    classes=[8, 9, 10, 11, 3],
    passthrough=[],
    skip=["M_HeadLamp"],  # emissive lamp keeps its own material
)


def _base(name):
    import re
    return re.sub(r"\.\d{3}$", "", name)


def _merge_materials(obj):
    """Blender suffixes duplicates (M_Concrete.001...). Collapse to one slot per base name so
    Godot can match materials by name and the model needs far fewer draw calls."""
    mesh = obj.data
    names = [_base(obj.material_slots[p.material_index].material.name) for p in mesh.polygons]
    uniq = list(dict.fromkeys(names))
    old = [m for m in mesh.materials]
    first = {}
    for m in old:
        first.setdefault(_base(m.name), m)
    mesh.materials.clear()
    for n in uniq:
        m = bpy.data.materials.new(n + "_tmp")
        m.use_nodes = True
        src = first[n].node_tree.nodes["Principled BSDF"].inputs
        dst = m.node_tree.nodes["Principled BSDF"].inputs
        for k in ("Base Color", "Roughness", "Metallic"):
            dst[k].default_value = src[k].default_value
        mesh.materials.append(m)
    mesh.polygons.foreach_set("material_index", np.array([uniq.index(n) for n in names], np.int32))
    mesh.update()
    for m in old:
        bpy.data.materials.remove(m)
    for i, n in enumerate(uniq):
        mesh.materials[i].name = n


def _uv_shift(obj, slot_idx_set, du):
    mesh = obj.data
    uv = mesh.uv_layers.active.data
    for p in mesh.polygons:
        if p.material_index in slot_idx_set:
            for li in p.loop_indices:
                uv[li].uv[0] += du


def _repack_selected(obj, keep_slots):
    _select_only(obj)
    try:
        bpy.context.scene.tool_settings.use_uv_select_sync = True
    except Exception:
        pass
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="DESELECT")
    for i in keep_slots:
        obj.active_material_index = i
        bpy.ops.object.material_slot_select()
    try:
        bpy.ops.uv.average_islands_scale()
        bpy.ops.uv.pack_islands(rotate=True, margin=0.004)
    except Exception as ex:
        print("UV repack skipped:", ex)
    bpy.ops.object.mode_set(mode="OBJECT")


def _process(obj, size, tag, texdir, cfg=None):
    print(f"PBR {tag}: {size}px")
    global ID_ORDER, PASSTHROUGH
    skip_slots = []
    if cfg is not None:
        ID_ORDER, PASSTHROUGH = cfg["id_order"], cfg["passthrough"]
        _merge_materials(obj)
        orig_mats = list(obj.data.materials)  # slots get swapped to bake helpers below
        skip_slots = [i for i, sl in enumerate(obj.material_slots) if _base(sl.material.name) in cfg["skip"]]
        keep_slots = [i for i in range(len(obj.material_slots)) if i not in skip_slots]
        if not keep_slots:
            print("  nothing to bake")
            return
    mesh = obj.data
    names = [_base(obj.material_slots[p.material_index].material.name) for p in mesh.polygons]
    slot_names = [_base(s.material.name) for s in obj.material_slots]

    if cfg is None:
        _repack_uvs(obj)
    else:
        _repack_selected(obj, keep_slots)
        _uv_shift(obj, set(skip_slots), 5.0)  # park unbaked faces outside the 0..1 bake area

    img_id = _new_float_image(f"{tag}_bake_id", size)
    img_ao = _new_float_image(f"{tag}_bake_ao", size)
    img_edge = _new_float_image(f"{tag}_bake_edge", size)

    def idval(n):
        return (ID_ORDER.index(n) + 1) / 16.0 if n in ID_ORDER else 15 / 16.0

    _bake(obj, "EMIT", [_emit_mat(f"{tag}_id{i}", img_id, color=(idval(n),) * 3)
                        for i, n in enumerate(slot_names)], 1)
    _bake(obj, "AO", [_emit_mat(f"{tag}_ao{i}", img_ao, color=(0.0,) * 3)
                      for i in range(len(slot_names))], 32)
    # Flat shading for this pass only: with smooth shading, the interpolated normals of big faces differ
    # from the true normal everywhere and the mask would light up the whole surface.
    _select_only(obj)
    bpy.ops.object.shade_flat()
    _bake(obj, "EMIT", [_emit_mat(f"{tag}_edge{i}", img_edge, build=_build_edge)
                        for i in range(len(slot_names))], 16)
    _select_only(obj)
    bpy.ops.object.shade_smooth()

    raw_id = _read(img_id)[..., 0] * 16.0
    covered = raw_id > 0.5
    pos = np.clip(np.rint(raw_id).astype(np.int32) - 1, 0, len(ID_ORDER) - 1)
    classes = np.array(cfg["classes"] if cfg else list(range(len(ID_ORDER))), np.int32)
    idx = np.where(covered, classes[pos], 99)
    ao = np.clip(_read(img_ao)[..., 0], 0.0, 1.0)
    edge = smooth(0.05, 0.5, np.clip(_read(img_edge)[..., 0], 0.0, 1.0))
    edge = np.clip(blur3(blur3(edge)) * 1.6, 0.0, 1.0) * covered
    print(f"  masks: ao mean {ao[covered].mean():.3f}, edge coverage {(edge[covered] > 0.5).mean():.3f}, "
          f"ids {np.unique(idx).tolist()}, texels used {covered.mean():.2f}")

    alb, rough, metal, height = compose(idx, ao, edge, seed=7 + sum(map(ord, tag)) % 97)
    nrm = normal_from_height(height, 4.0)
    orm = np.stack([ao, rough, metal], axis=-1)

    a_img = _png(f"{tag}_albedo", to_srgb(alb), texdir, "sRGB")
    o_img = _png(f"{tag}_orm", orm, texdir, "Non-Color")
    n_img = _png(f"{tag}_normal", nrm, texdir, "Non-Color")

    # contact sheet for a quick visual check
    step = max(size // 384, 1)
    sheet = np.concatenate([to_srgb(alb)[::step, ::step], np.repeat(rough[::step, ::step, None], 3, 2),
                            np.repeat(metal[::step, ::step, None], 3, 2), nrm[::step, ::step],
                            np.repeat(ao[::step, ::step, None], 3, 2),
                            np.repeat(edge[::step, ::step, None], 3, 2)], axis=1)
    _png(f"{tag}_sheet", sheet, texdir, "Non-Color")

    # swap materials: one PBR material for everything opaque, glass/energy keep their own
    pbr = _pbr_material(tag, a_img, o_img, n_img)
    if cfg is not None:
        _uv_shift(obj, set(skip_slots), -5.0)
        conc = [(i, orig_mats[i]) for i in skip_slots]
        orig_idx = np.array([p.material_index for p in mesh.polygons], np.int32)
        mesh.materials.clear()
        mesh.materials.append(pbr)
        for _, m in conc:
            mesh.materials.append(m)
        remap = {i: 0 for i in range(len(slot_names))}
        for k, (i, _) in enumerate(conc):
            remap[i] = 1 + k
        mesh.polygons.foreach_set("material_index", np.array([remap[i] for i in orig_idx], np.int32))
        mesh.update()
        for img in (img_id, img_ao, img_edge):
            bpy.data.images.remove(img)
        return
    keep = [bpy.data.materials[n] for n in PASSTHROUGH if n in names]
    mesh.materials.clear()
    mesh.materials.append(pbr)
    for m in keep:
        mesh.materials.append(m)
    new_idx = np.array([0 if n not in PASSTHROUGH else 1 + [k.name for k in keep].index(n) for n in names],
                       dtype=np.int32)
    mesh.polygons.foreach_set("material_index", new_idx)
    mesh.update()

    for img in (img_id, img_ao, img_edge):
        bpy.data.images.remove(img)


def apply(targets, texdir, cfg=None):
    """targets: list of (object, texture size, tag). cfg=ENV_CFG for the environment kit."""
    os.makedirs(texdir, exist_ok=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    if sc.world is None:
        sc.world = bpy.data.worlds.new("BakeWorld")
    try:
        sc.world.light_settings.distance = 0.04  # AO reaches 4 cm: crisp local cavities only
    except Exception as ex:
        print("AO distance not set:", ex)
    for obj, size, tag in targets:
        _process(obj, size, tag, texdir, cfg)
