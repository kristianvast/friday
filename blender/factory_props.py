from __future__ import annotations

import math

import bpy
from mathutils import Matrix, Vector

from blender.macbook_pencil import box_prism, join_into, rounded_rect_prism
from blender.materials import assign_material, polish_mesh
from blender.robot_arm import conduit_tube, cyl_along, smooth_bezier_pts


def _build_carrier_pallet(name: str, mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    tray = rounded_rect_prism(name, 1.12, 0.88, 0.052, 0.08, col, corner_segs=3)
    assign_material(tray, mats["DarkAnodized"])
    polish_mesh(tray, bevel_width=0.006, bevel_segments=1, smooth_angle_deg=35.0)

    rim = rounded_rect_prism("PalletRim", 1.15, 0.91, 0.018, 0.085, col, corner_segs=3)
    rim.location = (0.0, 0.0, 0.022)
    assign_material(rim, mats["BrushedTitanium"])

    tag = box_prism("PalletRFID", 0.28, 0.018, 0.014, col)
    tag.location = (0.0, -0.452, 0.024)
    assign_material(tag, mats["FridayMintLED"])

    parts: list[bpy.types.Object] = [rim, tag]
    for sx in (-0.48, 0.48):
        for sy in (-0.36, 0.36):
            pin = cyl_along("LocatorPin", 0.024, 0.020, 0.028, "Z", (sx, sy, 0.064), col, segs=8, bevel_width=0.0)
            assign_material(pin, mats["AnodizedSilver"])
            parts.append(pin)
    return join_into(tray, parts)


def build_conveyor_mac_closed(mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    pallet = _build_carrier_pallet("ConveyorMacClosed", mats, col)
    base = rounded_rect_prism("ClosedMacBase", 0.94, 0.66, 0.022, 0.048, col, corner_segs=3)
    base.location = (0.0, 0.0, 0.052)
    assign_material(base, mats["AnodizedSilver"])

    seam = rounded_rect_prism("ClosedMacSeam", 0.92, 0.64, 0.005, 0.044, col, corner_segs=2)
    seam.location = (0.0, 0.0, 0.074)
    assign_material(seam, mats["DarkAnodized"])

    lid = rounded_rect_prism("ClosedMacLid", 0.94, 0.66, 0.018, 0.048, col, corner_segs=3)
    lid.location = (0.0, 0.0, 0.079)
    assign_material(lid, mats["AnodizedSilver"])
    polish_mesh(lid, bevel_width=0.004, bevel_segments=1, smooth_angle_deg=35.0)
    return join_into(pallet, [base, seam, lid])


def build_conveyor_mac_open(mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    pallet = _build_carrier_pallet("ConveyorMacOpen", mats, col)
    base = rounded_rect_prism("OpenMacBase", 0.94, 0.66, 0.028, 0.048, col, corner_segs=3)
    base.location = (0.0, -0.02, 0.052)
    assign_material(base, mats["SpaceBlackMetal"])

    kb = box_prism("OpenMacKB", 0.80, 0.32, 0.006, col)
    kb.location = (0.0, 0.06, 0.078)
    assign_material(kb, mats["KeycapMatte"])

    pad = box_prism("OpenMacPad", 0.30, 0.18, 0.004, col)
    pad.location = (0.0, -0.21, 0.078)
    assign_material(pad, mats["TrackpadGlass"])

    lid_rot = Matrix.Rotation(math.radians(76.0), 4, "X")
    lid = rounded_rect_prism("OpenMacLid", 0.94, 0.62, 0.018, 0.045, col, corner_segs=3)
    assign_material(lid, mats["SpaceBlackMetal"])
    if isinstance(lid.data, bpy.types.Mesh):
        lid.data.transform(Matrix.Translation((0.0, 0.31, -0.018)))
        lid.data.transform(lid_rot)
        lid.data.transform(Matrix.Translation((0.0, 0.29, 0.080)))

    scr = rounded_rect_prism("OpenMacScreen", 0.88, 0.56, 0.005, 0.032, col, corner_segs=2)
    assign_material(scr, mats["ConveyorScreenGlow"])
    if isinstance(scr.data, bpy.types.Mesh):
        scr.data.transform(Matrix.Translation((0.0, 0.31, 0.001)))
        scr.data.transform(lid_rot)
        scr.data.transform(Matrix.Translation((0.0, 0.29, 0.080)))

    eyes: list[bpy.types.Object] = []
    for ex in (-0.08, 0.08):
        eye = rounded_rect_prism("BootEye", 0.065, 0.11, 0.006, 0.022, col, corner_segs=2)
        assign_material(eye, mats["FridayMintLED"])
        if isinstance(eye.data, bpy.types.Mesh):
            eye.data.transform(Matrix.Translation((ex, 0.33, 0.005)))
            eye.data.transform(lid_rot)
            eye.data.transform(Matrix.Translation((0.0, 0.29, 0.080)))
        eyes.append(eye)
    return join_into(pallet, [base, kb, pad, lid, scr] + eyes)


def build_scanner_gate(mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    bridge = rounded_rect_prism("ScannerGate", 3.16, 0.36, 0.22, 0.06, col, corner_segs=3)
    bridge.location = (0.0, 0.0, 2.08)
    assign_material(bridge, mats["BrushedTitanium"])
    polish_mesh(bridge, bevel_width=0.008, bevel_segments=1, smooth_angle_deg=35.0)

    parts: list[bpy.types.Object] = []
    for sx in (-1.48, 1.48):
        foot = rounded_rect_prism("GateFoot", 0.42, 0.52, 0.08, 0.06, col, corner_segs=2)
        foot.location = (sx, 0.0, 0.0)
        assign_material(foot, mats["BrushedTitanium"])
        leg = rounded_rect_prism("GateLeg", 0.20, 0.30, 2.04, 0.04, col, corner_segs=2)
        leg.location = (sx, 0.0, 0.08)
        assign_material(leg, mats["DarkAnodized"])
        beacon = cyl_along("GateBeacon", 0.055, 0.055, 0.09, "Z", (sx, 0.0, 2.345), col, segs=12, bevel_width=0.0)
        assign_material(beacon, mats["FridayMintLED"])
        parts.extend([foot, leg, beacon])

    for lx in (-0.74, 0.74):
        pod = rounded_rect_prism("SensorPod", 0.54, 0.28, 0.14, 0.04, col, corner_segs=2)
        pod.location = (lx, 0.0, 1.95)
        assign_material(pod, mats["SpaceBlackMetal"])
        lens = box_prism("SensorBar", 0.42, 0.06, 0.025, col)
        lens.location = (lx, 0.0, 1.935)
        assign_material(lens, mats["TelemetryCyanLED"])
        beam = box_prism("ScanLaser", 0.92, 0.014, 0.44, col)
        beam.location = (lx, 0.0, 1.48)
        assign_material(beam, mats["ScannerLaserMat"])
        edge = box_prism("ScanLaserEdge", 0.92, 0.020, 0.022, col)
        edge.location = (lx, 0.0, 1.47)
        assign_material(edge, mats["FridayMintLED"])
        parts.extend([pod, lens, beam, edge])
    return join_into(bridge, parts)


def build_telemetry_rack(mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    foot = rounded_rect_prism("TelemetryRack", 1.08, 0.88, 0.08, 0.08, col, corner_segs=2)
    assign_material(foot, mats["BrushedTitanium"])

    body = rounded_rect_prism("RackCabinet", 0.96, 0.76, 2.94, 0.06, col, corner_segs=3)
    body.location = (0.0, 0.0, 0.08)
    assign_material(body, mats["SpaceBlackMetal"])
    polish_mesh(body, bevel_width=0.008, bevel_segments=1, smooth_angle_deg=35.0)

    cap = rounded_rect_prism("RackCap", 1.00, 0.80, 0.07, 0.06, col, corner_segs=2)
    cap.location = (0.0, 0.0, 3.02)
    assign_material(cap, mats["AnodizedSilver"])

    parts: list[bpy.types.Object] = [body, cap]
    for b_idx in range(4):
        bz = 0.55 + b_idx * 0.58
        blade = box_prism("RackBlade", 0.82, 0.04, 0.42, col)
        blade.location = (0.0, -0.375, bz)
        assign_material(blade, mats["DarkAnodized"])
        led = box_prism("RackLED", 0.56, 0.02, 0.028, col)
        led.location = (0.0, -0.392, bz + 0.30)
        assign_material(led, mats["FridayMintLED" if b_idx % 2 == 0 else "TelemetryCyanLED"])
        parts.extend([blade, led])
    return join_into(foot, parts)


def build_corridor_gantry_bay(mats: dict[str, bpy.types.Material], col: bpy.types.Collection) -> bpy.types.Object:
    bay_d = 4.86
    monorail = box_prism("CorridorGantryBay", 0.34, bay_d, 0.28, col)
    monorail.location = (0.0, 0.0, 7.52)
    assign_material(monorail, mats["FactoryColumnSteel"])

    roof_flat = box_prism("RoofDeck", 15.8, bay_d, 0.18, col)
    roof_flat.location = (0.0, 0.0, 7.86)
    assign_material(roof_flat, mats["FactoryWallPanel"])

    parts: list[bpy.types.Object] = [roof_flat]
    for side in (-1.0, 1.0):
        px = side * 7.35
        pfoot = rounded_rect_prism("PillarFoot", 0.68, 0.72, 0.12, 0.08, col, corner_segs=2)
        pfoot.location = (px, 0.0, 0.0)
        assign_material(pfoot, mats["BrushedTitanium"])

        pillar = rounded_rect_prism("GantryPillar", 0.42, 0.48, 7.75, 0.05, col, corner_segs=2)
        pillar.location = (px, 0.0, 0.12)
        assign_material(pillar, mats["FactoryColumnSteel"])

        wall = box_prism("WallPanel", 0.22, bay_d, 7.95, col)
        wall.location = (side * 7.72, 0.0, 0.0)
        assign_material(wall, mats["FactoryWallPanel"])

        bus_pow = cyl_along("WallBusPower", 0.055, 0.055, bay_d, "Y", (side * 7.06, 0.0, 1.75), col, segs=8, bevel_width=0.0)
        assign_material(bus_pow, mats["AnodizedSilver"])
        bus_cyan = cyl_along("WallBusCyan", 0.032, 0.032, bay_d, "Y", (side * 7.06, 0.0, 3.35), col, segs=8, bevel_width=0.0)
        assign_material(bus_cyan, mats["TelemetryCyanLED"])
        bus_mint = cyl_along("WallBusMint", 0.032, 0.032, bay_d, "Y", (side * 7.06, 0.0, 4.95), col, segs=8, bevel_width=0.0)
        assign_material(bus_mint, mats["FridayMintLED"])

        tray = box_prism("OverheadTray", 0.58, bay_d, 0.12, col)
        tray.location = (side * 5.02, 0.0, 6.84)
        assign_material(tray, mats["DarkAnodized"])

        light = box_prism("TrofferLight", 0.32, 3.40, 0.06, col)
        light.location = (side * 2.75, 0.0, 7.42)
        assign_material(light, mats["StudioStripLight"])

        umb_pts = smooth_bezier_pts(Vector((side * 5.02, 0.12, 6.84)), Vector((side * 5.55, 0.36, 5.10)), Vector((side * 5.45, 0.62, 3.40)), Vector((side * 5.00, 0.78, 2.45)), 10)
        umb = conduit_tube("DropUmbilical", umb_pts, 0.048, col, ring_segs=7)
        assign_material(umb, mats["ConduitBraided"])
        parts.extend([pfoot, pillar, wall, bus_pow, bus_cyan, bus_mint, tray, light, umb])

    rafter_pts = smooth_bezier_pts(Vector((-7.35, 0.0, 6.76)), Vector((-4.8, 0.0, 7.72)), Vector((4.8, 0.0, 7.72)), Vector((7.35, 0.0, 6.76)), 12)
    rafter = conduit_tube("RoofTruss", rafter_pts, 0.16, col, ring_segs=10)
    assign_material(rafter, mats["FactoryColumnSteel"])
    parts.append(rafter)
    return join_into(monorail, parts)
