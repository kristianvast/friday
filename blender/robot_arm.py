from __future__ import annotations

import math

import bmesh
import bpy
from mathutils import Matrix, Vector

from blender.kinematics import ArmGeometrySpec
from blender.macbook_pencil import box_prism, join_into, new_mesh_obj, rounded_rect_prism
from blender.materials import assign_material, polish_mesh


def lofted_capsule_beam(
    name: str,
    z0: float,
    z1: float,
    radii_profile: list[tuple[float, float, float]],
    dome_bot: float,
    dome_top: float,
    col: bpy.types.Collection,
    ring_segs: int = 20,
) -> bpy.types.Object:
    bm = bmesh.new()
    rings: list[list[bmesh.types.BMVert]] = []
    _, rx0, ry0 = radii_profile[0]
    _, rx1, ry1 = radii_profile[-1]

    for d_idx in range(3, 0, -1):
        ang_d = (math.pi * 0.5) * (d_idx / 4.0)
        sc, zc = math.cos(ang_d), z0 - math.sin(ang_d) * dome_bot
        rings.append([bm.verts.new((math.cos(2.0 * math.pi * s / ring_segs) * rx0 * sc, math.sin(2.0 * math.pi * s / ring_segs) * ry0 * sc, zc)) for s in range(ring_segs)])

    for frac, rx, ry in radii_profile:
        z = z0 + (z1 - z0) * frac
        rings.append([bm.verts.new((math.cos(2.0 * math.pi * s / ring_segs) * rx, math.sin(2.0 * math.pi * s / ring_segs) * ry, z)) for s in range(ring_segs)])

    for d_idx in range(1, 4):
        ang_d = (math.pi * 0.5) * (d_idx / 4.0)
        sc, zc = math.cos(ang_d), z1 + math.sin(ang_d) * dome_top
        rings.append([bm.verts.new((math.cos(2.0 * math.pi * s / ring_segs) * rx1 * sc, math.sin(2.0 * math.pi * s / ring_segs) * ry1 * sc, zc)) for s in range(ring_segs)])

    for r_idx in range(len(rings) - 1):
        r_a, r_b = rings[r_idx], rings[r_idx + 1]
        for s in range(ring_segs):
            sn = (s + 1) % ring_segs
            bm.faces.new((r_a[s], r_a[sn], r_b[sn], r_b[s]))

    pole_bot = bm.verts.new((0.0, 0.0, z0 - dome_bot))
    pole_top = bm.verts.new((0.0, 0.0, z1 + dome_top))
    for s in range(ring_segs):
        sn = (s + 1) % ring_segs
        bm.faces.new((rings[0][sn], rings[0][s], pole_bot))
        bm.faces.new((rings[-1][s], rings[-1][sn], pole_top))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    obj = new_mesh_obj(name, bm, col)
    polish_mesh(obj, smooth_angle_deg=65.0)
    return obj


def cyl_along(
    name: str,
    r1: float,
    r2: float,
    depth: float,
    axis: str,
    center: tuple[float, float, float],
    col: bpy.types.Collection,
    segs: int = 20,
    bevel_width: float = 0.006,
) -> bpy.types.Object:
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=segs, radius1=r1, radius2=r2, depth=depth)
    if axis == "X":
        bmesh.ops.rotate(bm, verts=bm.verts, matrix=Matrix.Rotation(math.pi * 0.5, 3, "Y"))
    elif axis == "Y":
        bmesh.ops.rotate(bm, verts=bm.verts, matrix=Matrix.Rotation(math.pi * 0.5, 3, "X"))
    bmesh.ops.translate(bm, verts=bm.verts, vec=center)
    obj = new_mesh_obj(name, bm, col)
    polish_mesh(obj, bevel_width=bevel_width, bevel_segments=1, smooth_angle_deg=48.0)
    return obj


def smooth_bezier_pts(p0: Vector, p1: Vector, p2: Vector, p3: Vector, count: int = 12) -> list[Vector]:
    return [
        (p0 * ((1.0 - i / (count - 1)) ** 3))
        + (p1 * (3.0 * ((1.0 - i / (count - 1)) ** 2) * (i / (count - 1))))
        + (p2 * (3.0 * (1.0 - i / (count - 1)) * ((i / (count - 1)) ** 2)))
        + (p3 * ((i / (count - 1)) ** 3))
        for i in range(count)
    ]


def conduit_tube(name: str, pts: list[Vector], radius: float, col: bpy.types.Collection, ring_segs: int = 8) -> bpy.types.Object:
    bm = bmesh.new()
    rings: list[list[bmesh.types.BMVert]] = []
    for idx, p in enumerate(pts):
        tang = (pts[1] - pts[0] if idx == 0 else pts[-1] - pts[-2] if idx == len(pts) - 1 else pts[idx + 1] - pts[idx - 1]).normalized()
        ref = Vector((0.0, 1.0, 0.0)) if abs(tang.y) < 0.9 else Vector((1.0, 0.0, 0.0))
        u_ax = tang.cross(ref).normalized()
        v_ax = tang.cross(u_ax).normalized()
        rings.append([bm.verts.new(p + (u_ax * math.cos(2.0 * math.pi * s / ring_segs) + v_ax * math.sin(2.0 * math.pi * s / ring_segs)) * radius) for s in range(ring_segs)])
    for i in range(len(rings) - 1):
        for s in range(ring_segs):
            sn = (s + 1) % ring_segs
            bm.faces.new((rings[i][s], rings[i][sn], rings[i + 1][sn], rings[i + 1][s]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    obj = new_mesh_obj(name, bm, col)
    polish_mesh(obj, smooth_angle_deg=65.0)
    return obj


def build_robot_arm_links(
    spec: ArmGeometrySpec, mats: dict[str, bpy.types.Material], col: bpy.types.Collection
) -> dict[str, bpy.types.Object]:
    tz = spec.turret_z
    base = cyl_along("ArmLink0_Base", 0.74, 0.68, 0.11, "Z", (0.0, 0.0, 0.055), col, segs=22)
    assign_material(base, mats["BrushedTitanium"])
    ped = cyl_along("BasePedestal", 0.56, 0.46, tz - 0.24, "Z", (0.0, 0.0, 0.11 + (tz - 0.24) * 0.5), col, segs=22)
    assign_material(ped, mats["DarkAnodized"])
    slew = cyl_along("BaseSlew", 0.50, 0.47, 0.13, "Z", (0.0, 0.0, tz - 0.065), col, segs=22)
    assign_material(slew, mats["AnodizedSilver"])
    mint_ring = cyl_along("BaseMintLED", 0.508, 0.508, 0.026, "Z", (0.0, 0.0, tz - 0.045), col, segs=22, bevel_width=0.0)
    assign_material(mint_ring, mats["FridayMintLED"])
    jbox = rounded_rect_prism("ServoJunction", 0.46, 0.34, 0.56, 0.05, col, corner_segs=2)
    jbox.location = (0.0, 0.52, 0.18)
    assign_material(jbox, mats["SpaceBlackMetal"])
    jled = box_prism("JunctionLED", 0.24, 0.02, 0.022, col)
    jled.location = (0.0, 0.692, 0.64)
    assign_material(jled, mats["TelemetryCyanLED"])

    base_parts: list[bpy.types.Object] = [ped, slew, mint_ring, jbox, jled]
    for g_idx in range(6):
        ang = 2.0 * math.pi * (g_idx / 6.0)
        rib = box_prism("Gusset", 0.18, 0.055, 0.58, col)
        if isinstance(rib.data, bpy.types.Mesh):
            rib.data.transform(Matrix.Translation((0.52, 0.0, 0.10)))
            rib.data.transform(Matrix.Rotation(ang, 4, "Z"))
        assign_material(rib, mats["BrushedTitanium"])
        base_parts.append(rib)
    for b_idx in range(10):
        ang = 2.0 * math.pi * (b_idx / 10.0)
        bolt = cyl_along("AnchorBolt", 0.028, 0.028, 0.036, "Z", (math.cos(ang) * 0.62, math.sin(ang) * 0.62, 0.125), col, segs=8, bevel_width=0.0)
        assign_material(bolt, mats["DarkAnodized"])
        base_parts.append(bolt)
    join_into(base, base_parts)

    sh_local = spec.shoulder_z - tz
    turret = lofted_capsule_beam(
        "ArmLink1_Turret", 0.02, sh_local + 0.08, [(0.0, 0.45, 0.45), (0.30, 0.40, 0.42), (0.70, 0.31, 0.35), (1.0, 0.27, 0.32)], 0.02, 0.12, col
    )
    assign_material(turret, mats["RobotStudioWhite"])
    seam0 = cyl_along("TurretSeam", 0.46, 0.46, 0.032, "Z", (0.0, 0.0, 0.018), col, segs=22, bevel_width=0.0)
    assign_material(seam0, mats["DarkAnodized"])
    cdrive = cyl_along("CounterDrive", 0.21, 0.19, 0.44, "X", (-0.32, 0.0, sh_local * 0.55), col, segs=18)
    assign_material(cdrive, mats["SpaceBlackMetal"])
    cap_l = cyl_along("ShoulderCapL", 0.31, 0.28, 0.12, "Y", (0.0, 0.37, sh_local), col, segs=20)
    cap_r = cyl_along("ShoulderCapR", 0.31, 0.28, 0.12, "Y", (0.0, -0.37, sh_local), col, segs=20)
    assign_material(cap_l, mats["BrushedTitanium"])
    assign_material(cap_r, mats["BrushedTitanium"])
    ring_l = cyl_along("ShoulderRingL", 0.315, 0.315, 0.028, "Y", (0.0, 0.305, sh_local), col, segs=20, bevel_width=0.0)
    ring_r = cyl_along("ShoulderRingR", 0.315, 0.315, 0.028, "Y", (0.0, -0.305, sh_local), col, segs=20, bevel_width=0.0)
    assign_material(ring_l, mats["DarkAnodized"])
    assign_material(ring_r, mats["DarkAnodized"])
    join_into(turret, [seam0, cdrive, cap_l, cap_r, ring_l, ring_r])

    l1 = spec.upper_len
    upper = lofted_capsule_beam(
        "ArmLink2_Upper", 0.0, l1, [(0.0, 0.24, 0.27), (0.20, 0.22, 0.25), (0.48, 0.185, 0.21), (0.76, 0.185, 0.21), (1.0, 0.21, 0.235)], 0.12, 0.12, col
    )
    assign_material(upper, mats["RobotStudioWhite"])
    band_low = lofted_capsule_beam("UpperBandLow", l1 * 0.18, l1 * 0.24, [(0.0, 0.228, 0.258), (1.0, 0.218, 0.248)], 0.005, 0.005, col, ring_segs=18)
    band_high = lofted_capsule_beam("UpperBandHigh", l1 * 0.76, l1 * 0.82, [(0.0, 0.194, 0.218), (1.0, 0.204, 0.228)], 0.005, 0.005, col, ring_segs=18)
    assign_material(band_low, mats["AnodizedSilver"])
    assign_material(band_high, mats["AnodizedSilver"])
    spine_ch = box_prism("UpperSpine", 0.10, 0.46, l1 * 0.46, col)
    spine_ch.location = (0.0, 0.0, l1 * 0.27)
    assign_material(spine_ch, mats["DarkAnodized"])

    u_parts: list[bpy.types.Object] = [band_low, band_high, spine_ch]
    for cy_off in (-0.085, 0.085):
        pts = smooth_bezier_pts(Vector((-0.21, cy_off, l1 * 0.14)), Vector((-0.52, cy_off, l1 * 0.34)), Vector((-0.52, cy_off, l1 * 0.68)), Vector((-0.20, cy_off, l1 * 0.86)), count=12)
        hose = conduit_tube("UpperConduit", pts, 0.036, col)
        assign_material(hose, mats["ConduitBraided"])
        u_parts.append(hose)
    clamp_a = box_prism("ClampA", 0.12, 0.28, 0.055, col)
    clamp_a.location = (-0.22, 0.0, l1 * 0.13)
    clamp_b = box_prism("ClampB", 0.12, 0.28, 0.055, col)
    clamp_b.location = (-0.21, 0.0, l1 * 0.85)
    assign_material(clamp_a, mats["DarkAnodized"])
    assign_material(clamp_b, mats["DarkAnodized"])
    u_parts.extend([clamp_a, clamp_b])
    join_into(upper, u_parts)

    l2 = spec.forearm_len
    fore = lofted_capsule_beam(
        "ArmLink3_Forearm", 0.08, l2 - 0.08, [(0.0, 0.20, 0.21), (0.28, 0.175, 0.182), (0.68, 0.132, 0.136), (1.0, 0.112, 0.114)], 0.08, 0.06, col
    )
    assign_material(fore, mats["RobotStudioWhite"])
    j4_motor = cyl_along("ElbowRearMotor", 0.185, 0.165, 0.42, "Z", (0.0, 0.0, -0.21), col, segs=18)
    assign_material(j4_motor, mats["SpaceBlackMetal"])
    j4_cap = cyl_along("ElbowRearCap", 0.168, 0.152, 0.06, "Z", (0.0, 0.0, -0.44), col, segs=18)
    assign_material(j4_cap, mats["BrushedTitanium"])
    elb_drum = cyl_along("ElbowDrum", 0.235, 0.235, 0.46, "Y", (0.0, 0.0, 0.0), col, segs=20)
    assign_material(elb_drum, mats["RobotStudioWhite"])
    elb_cap_l = cyl_along("ElbowCapL", 0.225, 0.205, 0.075, "Y", (0.0, 0.265, 0.0), col, segs=20)
    elb_cap_r = cyl_along("ElbowCapR", 0.225, 0.205, 0.075, "Y", (0.0, -0.265, 0.0), col, segs=20)
    assign_material(elb_cap_l, mats["BrushedTitanium"])
    assign_material(elb_cap_r, mats["BrushedTitanium"])
    elb_mint = cyl_along("ElbowMint", 0.230, 0.230, 0.018, "Y", (0.0, 0.232, 0.0), col, segs=20, bevel_width=0.0)
    assign_material(elb_mint, mats["FridayMintLED"])
    wrist_collar = cyl_along("ForearmWristCollar", 0.122, 0.114, 0.085, "Z", (0.0, 0.0, l2 - 0.065), col, segs=18)
    assign_material(wrist_collar, mats["AnodizedSilver"])
    join_into(fore, [j4_motor, j4_cap, elb_drum, elb_cap_l, elb_cap_r, elb_mint, wrist_collar])

    bm_ws = bmesh.new()
    bmesh.ops.create_uvsphere(bm_ws, u_segments=16, v_segments=10, radius=0.122)
    wrist = new_mesh_obj("ArmLink4_WristChuck", bm_ws, col)
    assign_material(wrist, mats["AnodizedSilver"])
    polish_mesh(wrist, smooth_angle_deg=60.0)

    chuck_body = cyl_along("ChuckBody", 0.098, 0.076, 0.13, "Z", (0.0, 0.0, -0.095), col, segs=16)
    assign_material(chuck_body, mats["BrushedTitanium"])
    chuck_ring = cyl_along("ChuckMintRing", 0.102, 0.102, 0.018, "Z", (0.0, 0.0, -0.058), col, segs=16, bevel_width=0.0)
    assign_material(chuck_ring, mats["FridayMintLED"])
    collet_cone = cyl_along("ColletNose", 0.058, 0.076, 0.068, "Z", (0.0, 0.0, -0.188), col, segs=16)
    assign_material(collet_cone, mats["DarkAnodized"])

    jaws: list[bpy.types.Object] = [chuck_body, chuck_ring, collet_cone]
    for j_idx in range(3):
        jaw = box_prism("StylusJaw", 0.024, 0.032, 0.095, col)
        if isinstance(jaw.data, bpy.types.Mesh):
            jaw.data.transform(Matrix.Translation((0.048, 0.0, -0.245)))
            jaw.data.transform(Matrix.Rotation(2.0 * math.pi * (j_idx / 3.0), 4, "Z"))
        assign_material(jaw, mats["ElastomerGrip"])
        jaws.append(jaw)
    join_into(wrist, jaws)

    return {"ArmLink0_Base": base, "ArmLink1_Turret": turret, "ArmLink2_Upper": upper, "ArmLink3_Forearm": fore, "ArmLink4_WristChuck": wrist}
