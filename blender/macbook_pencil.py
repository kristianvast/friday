from __future__ import annotations

import math
from dataclasses import dataclass

import bmesh
import bpy
from mathutils import Matrix, Vector

from blender.materials import assign_material, polish_mesh


@dataclass(frozen=True, slots=True)
class WorkstationSpec:
    desk_z: float = 1.82
    body_w: float = 1.92
    body_d: float = 1.36
    body_h: float = 0.056
    hinge_y: float = 0.635
    hinge_z_rel: float = 0.064
    lid_w: float = 1.92
    lid_h: float = 1.30
    lid_thick: float = 0.032
    lid_tilt_deg: float = 12.0
    screen_w: float = 1.80
    screen_h: float = 1.14
    screen_v0: float = 0.082
    trackpad_y: float = -0.405
    trackpad_w: float = 0.62
    trackpad_d: float = 0.38
    right_opt_x: float = 0.44
    right_opt_y: float = -0.102
    return_key_x: float = 0.74
    return_key_y: float = 0.129
    key_top_rel_z: float = 0.068
    pen_length: float = 1.10
    pen_grip_from_nib: float = 0.76

    @property
    def hinge_z(self) -> float:
        return self.desk_z + self.hinge_z_rel

    @property
    def key_top_z(self) -> float:
        return self.desk_z + self.key_top_rel_z

    def screen_point(self, u: float, v: float, lift: float = 0.0) -> Vector:
        tilt = math.radians(self.lid_tilt_deg)
        v_axis = Vector((0.0, math.sin(tilt), math.cos(tilt)))
        normal = Vector((0.0, -math.cos(tilt), math.sin(tilt)))
        x = (u - 0.5) * self.screen_w
        base = Vector((x, self.hinge_y, self.hinge_z)) + v_axis * (self.screen_v0 + v * self.screen_h) + normal * 0.005
        return base + normal * lift

    def screen_normal(self) -> Vector:
        tilt = math.radians(self.lid_tilt_deg)
        return Vector((0.0, -math.cos(tilt), math.sin(tilt)))

    def trackpad_point(self, u: float, v: float, lift: float = 0.0) -> Vector:
        return Vector(((u - 0.5) * self.trackpad_w, self.trackpad_y + (v - 0.5) * self.trackpad_d, self.desk_z + self.body_h + 0.004 + lift))


def new_mesh_obj(name: str, bm: bmesh.types.BMesh, col: bpy.types.Collection) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    col.objects.link(obj)
    return obj


def box_prism(name: str, w: float, d: float, h: float, col: bpy.types.Collection) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, verts=bm.verts, vec=(w, d, h))
    bmesh.ops.translate(bm, verts=bm.verts, vec=(0.0, 0.0, h * 0.5))
    return new_mesh_obj(name, bm, col)


def rounded_rect_prism(
    name: str, w: float, d: float, h: float, corner_r: float, col: bpy.types.Collection, corner_segs: int = 4
) -> bpy.types.Object:
    bm = bmesh.new()
    hw, hd = max(0.001, w * 0.5 - corner_r), max(0.001, d * 0.5 - corner_r)
    centers = [(hw, hd, 0.0), (-hw, hd, math.pi * 0.5), (-hw, -hd, math.pi), (hw, -hd, math.pi * 1.5)]
    verts_bot = [
        bm.verts.new((cx + math.cos(a0 + (math.pi * 0.5) * (s / corner_segs)) * corner_r, cy + math.sin(a0 + (math.pi * 0.5) * (s / corner_segs)) * corner_r, 0.0))
        for cx, cy, a0 in centers
        for s in range(corner_segs + 1)
    ]
    face_bot = bm.faces.new(verts_bot)
    face_bot.normal_flip()
    extruded = bmesh.ops.extrude_face_region(bm, geom=[face_bot])
    top_verts = [ele for ele in extruded["geom"] if isinstance(ele, bmesh.types.BMVert)]
    bmesh.ops.translate(bm, verts=top_verts, vec=(0.0, 0.0, h))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return new_mesh_obj(name, bm, col)


def join_into(target: bpy.types.Object, parts: list[bpy.types.Object]) -> bpy.types.Object:
    bpy.ops.object.select_all(action="DESELECT")
    for p in parts:
        p.select_set(True)
    target.select_set(True)
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.join()
    if isinstance(target.data, bpy.types.Mesh) and target.location.length_squared > 1e-12:
        target.data.transform(Matrix.Translation(target.location))
        target.location = (0.0, 0.0, 0.0)
    target.select_set(False)
    return target


def _build_keyboard_keys(
    spec: WorkstationSpec, mats: dict[str, bpy.types.Material], col: bpy.types.Collection
) -> list[bpy.types.Object]:
    rows: list[tuple[float, float, list[tuple[float, bool]]]] = [
        (0.455, 0.062, [(1.25, False)] + [(1.0, False)] * 12 + [(1.05, False)]),
        (0.355, 0.086, [(1.0, False)] * 13 + [(1.55, False)]),
        (0.242, 0.086, [(1.45, False)] + [(1.0, False)] * 12 + [(1.1, False)]),
        (0.129, 0.086, [(1.72, False)] + [(1.0, False)] * 11 + [(1.82, False)]),
        (0.016, 0.086, [(2.18, False)] + [(1.0, False)] * 10 + [(2.36, False)]),
        (-0.102, 0.092, [(1.0, False), (1.0, False), (1.0, False), (1.32, False), (5.15, False), (1.32, False), (1.08, True), (0.92, False), (0.92, False), (0.92, False)]),
    ]
    out: list[bpy.types.Object] = []
    kb_w, gap = 1.60, 0.014
    for ry, kh, keys in rows:
        unit_sum = sum(u for u, _ in keys)
        avail = kb_w - gap * (len(keys) - 1)
        ux = -kb_w * 0.5
        for units, is_opt in keys:
            kw = avail * (units / unit_sum)
            k_obj = box_prism("Key", kw, kh, 0.011, col)
            k_obj.location = (ux + kw * 0.5, ry, spec.desk_z + spec.body_h + 0.001)
            assign_material(k_obj, mats["KeycapRightOption"] if is_opt else mats["KeycapMatte"])
            out.append(k_obj)
            ux += kw + gap
    return out


def build_macbook_air(
    spec: WorkstationSpec, mats: dict[str, bpy.types.Material], col: bpy.types.Collection
) -> tuple[bpy.types.Object, bpy.types.Object]:
    dz = spec.desk_z
    chassis = rounded_rect_prism("MacBookAir", spec.body_w, spec.body_d, spec.body_h, 0.085, col, corner_segs=4)
    chassis.location = (0.0, 0.0, dz)
    assign_material(chassis, mats["AnodizedSilver"])
    polish_mesh(chassis, bevel_width=0.009, bevel_segments=1, smooth_angle_deg=35.0)

    scoop = rounded_rect_prism("ThumbScoop", 0.32, 0.026, 0.012, 0.008, col, corner_segs=2)
    scoop.location = (0.0, -spec.body_d * 0.5 + 0.010, dz + spec.body_h - 0.0125)
    assign_material(scoop, mats["DarkAnodized"])

    well = rounded_rect_prism("KeyboardWell", 1.66, 0.68, 0.006, 0.03, col, corner_segs=2)
    well.location = (0.0, 0.16, dz + spec.body_h - 0.003)
    assign_material(well, mats["KeyboardWell"])

    pad = rounded_rect_prism("Trackpad", spec.trackpad_w, spec.trackpad_d, 0.004, 0.024, col, corner_segs=2)
    pad.location = (0.0, spec.trackpad_y, dz + spec.body_h - 0.001)
    assign_material(pad, mats["TrackpadGlass"])

    bm_h = bmesh.new()
    bmesh.ops.create_cone(bm_h, cap_ends=True, cap_tris=False, segments=12, radius1=0.028, radius2=0.028, depth=1.52)
    bmesh.ops.rotate(bm_h, verts=bm_h.verts, matrix=Matrix.Rotation(math.pi * 0.5, 3, "Y"))
    hinge = new_mesh_obj("Hinge", bm_h, col)
    hinge.location = (0.0, spec.hinge_y, spec.hinge_z - 0.008)
    assign_material(hinge, mats["DarkAnodized"])
    polish_mesh(hinge, smooth_angle_deg=45.0)

    lid_rot = Matrix.Rotation(math.pi * 0.5 - math.radians(spec.lid_tilt_deg), 4, "X")
    lid_shell = rounded_rect_prism("DisplayShell", spec.lid_w, spec.lid_h, spec.lid_thick, 0.075, col, corner_segs=4)
    assign_material(lid_shell, mats["AnodizedSilver"])
    polish_mesh(lid_shell, bevel_width=0.006, bevel_segments=1, smooth_angle_deg=35.0)
    if isinstance(lid_shell.data, bpy.types.Mesh):
        lid_shell.data.transform(Matrix.Translation((0.0, spec.lid_h * 0.5, -spec.lid_thick)))
        lid_shell.data.transform(lid_rot)
        lid_shell.data.transform(Matrix.Translation((0.0, spec.hinge_y, spec.hinge_z)))

    bezel = rounded_rect_prism("DisplayBezel", spec.lid_w - 0.022, spec.lid_h - 0.024, 0.004, 0.064, col, corner_segs=3)
    assign_material(bezel, mats["DisplayBezel"])
    if isinstance(bezel.data, bpy.types.Mesh):
        bezel.data.transform(Matrix.Translation((0.0, spec.lid_h * 0.5, -0.001)))
        bezel.data.transform(lid_rot)
        bezel.data.transform(Matrix.Translation((0.0, spec.hinge_y, spec.hinge_z)))

    notch = box_prism("DisplayNotch", 0.25, 0.048, 0.004, col)
    assign_material(notch, mats["DisplayBezel"])
    if isinstance(notch.data, bpy.types.Mesh):
        notch.data.transform(Matrix.Translation((0.0, spec.screen_v0 + spec.screen_h - 0.020, 0.0035)))
        notch.data.transform(lid_rot)
        notch.data.transform(Matrix.Translation((0.0, spec.hinge_y, spec.hinge_z)))

    join_into(chassis, [scoop, well, pad, hinge, lid_shell, bezel, notch] + _build_keyboard_keys(spec, mats, col))

    bm_s = bmesh.new()
    corners = [spec.screen_point(0.0, 0.0, -0.001), spec.screen_point(1.0, 0.0, -0.001), spec.screen_point(1.0, 1.0, -0.001), spec.screen_point(0.0, 1.0, -0.001)]
    s_verts = [bm_s.verts.new(c) for c in corners]
    face = bm_s.faces.new(tuple(s_verts))
    if face.normal.dot(spec.screen_normal()) < 0.0:
        face.normal_flip()
    uv_layer = bm_s.loops.layers.uv.new("UVMap")
    uv_coords = {s_verts[0]: (0.0, 0.0), s_verts[1]: (1.0, 0.0), s_verts[2]: (1.0, 1.0), s_verts[3]: (0.0, 1.0)}
    for loop in face.loops:
        loop[uv_layer].uv = uv_coords[loop.vert]
    screen_obj = new_mesh_obj("MacScreenSurface", bm_s, col)
    assign_material(screen_obj, mats["ScreenSurfaceMat"])
    return chassis, screen_obj


def _cone_seg(name: str, r1: float, r2: float, h: float, zc: float, mat: bpy.types.Material, col: bpy.types.Collection, segs: int = 28) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r1, radius2=r2, depth=h)
    bmesh.ops.translate(bm, verts=bm.verts, vec=(0.0, 0.0, zc))
    obj = new_mesh_obj(name, bm, col)
    assign_material(obj, mat)
    polish_mesh(obj, smooth_angle_deg=55.0)
    return obj


def build_apple_pencil(spec: WorkstationSpec, mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    radius, tip_h, nib_h, cone_h, collar_h = 0.048, 0.020, 0.068, 0.132, 0.034
    barrel_h = spec.pen_length - tip_h - nib_h - cone_h - collar_h - radius
    z0 = -spec.pen_grip_from_nib

    dot = _cone_seg("ApplePencil", 0.005, 0.011, tip_h, z0 + tip_h * 0.5, mats["DarkAnodized"], col, 12)
    nib = _cone_seg("PencilNib", 0.011, 0.023, nib_h, z0 + tip_h + nib_h * 0.5, mats["PencilNibMatte"], col, 14)
    cone = _cone_seg("PencilCone", 0.023, radius, cone_h, z0 + tip_h + nib_h + cone_h * 0.5, mats["PencilBodyWhite"], col, 16)

    z_bar = z0 + tip_h + nib_h + cone_h
    bm_bar = bmesh.new()
    bmesh.ops.create_cone(bm_bar, cap_ends=True, cap_tris=False, segments=16, radius1=radius, radius2=radius, depth=barrel_h)
    for v in bm_bar.verts:
        v.co.x = min(v.co.x, radius * 0.80)
    bmesh.ops.translate(bm_bar, verts=bm_bar.verts, vec=(0.0, 0.0, z_bar + barrel_h * 0.5))
    barrel = new_mesh_obj("PencilBarrel", bm_bar, col)
    assign_material(barrel, mats["PencilBodyWhite"])
    polish_mesh(barrel, bevel_width=0.002, bevel_segments=1, smooth_angle_deg=45.0)

    z_col = z_bar + barrel_h
    collar = _cone_seg("PencilCollar", radius * 0.99, radius * 0.99, collar_h, z_col + collar_h * 0.5, mats["PencilCollarSilver"], col, 16)

    bm_cap = bmesh.new()
    bmesh.ops.create_uvsphere(bm_cap, u_segments=14, v_segments=8, radius=radius * 0.98)
    bmesh.ops.translate(bm_cap, verts=bm_cap.verts, vec=(0.0, 0.0, z_col + collar_h))
    cap = new_mesh_obj("PencilCap", bm_cap, col)
    assign_material(cap, mats["PencilBodyWhite"])
    polish_mesh(cap, smooth_angle_deg=60.0)
    return join_into(dot, [nib, cone, barrel, collar, cap])


def build_station_desk(spec: WorkstationSpec, mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    dz = spec.desk_z
    foot = rounded_rect_prism("StationDesk", 0.88, 0.78, 0.07, 0.10, col, corner_segs=3)
    foot.location = (0.0, 0.14, 0.0)
    assign_material(foot, mats["DarkAnodized"])
    polish_mesh(foot, bevel_width=0.008, bevel_segments=1, smooth_angle_deg=35.0)

    ped_core = rounded_rect_prism("DeskColumn", 0.44, 0.40, dz - 0.15, 0.07, col, corner_segs=3)
    ped_core.location = (0.0, 0.16, 0.07)
    assign_material(ped_core, mats["DarkAnodized"])

    ped_rib = rounded_rect_prism("DeskRib", 0.16, 0.48, dz - 0.22, 0.03, col, corner_segs=2)
    ped_rib.location = (0.0, 0.16, 0.11)
    assign_material(ped_rib, mats["StudioDeskTrim"])

    top = rounded_rect_prism("DeskSurface", 2.28, 1.64, 0.085, 0.12, col, corner_segs=4)
    top.location = (0.0, 0.02, dz - 0.085)
    assign_material(top, mats["StudioDeskSurface"])
    polish_mesh(top, bevel_width=0.010, bevel_segments=1, smooth_angle_deg=35.0)

    trim = rounded_rect_prism("DeskTrim", 2.32, 1.68, 0.024, 0.13, col, corner_segs=4)
    trim.location = (0.0, 0.02, dz - 0.045)
    assign_material(trim, mats["StudioDeskTrim"])

    led = box_prism("DeskMintStrip", 1.24, 0.020, 0.014, col)
    led.location = (0.0, -0.805, dz - 0.038)
    assign_material(led, mats["FridayMintLED"])
    return join_into(foot, [ped_core, ped_rib, top, trim, led])
