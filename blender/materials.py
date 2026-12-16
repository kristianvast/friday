from __future__ import annotations

import math
from dataclasses import dataclass

import bpy


@dataclass(frozen=True, slots=True)
class PbrSpec:
    name: str
    base_color: tuple[float, float, float, float]
    metallic: float = 0.0
    roughness: float = 0.35
    specular: float = 0.5
    coat_weight: float = 0.0
    coat_roughness: float = 0.08
    anisotropic: float = 0.0
    emission_color: tuple[float, float, float, float] = (0.0, 0.0, 0.0, 1.0)
    emission_strength: float = 0.0
    alpha: float = 1.0


def srgb_to_linear(channel: float) -> float:
    return channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4


def hex_rgba(hex_str: str, alpha: float = 1.0) -> tuple[float, float, float, float]:
    clean = hex_str.lstrip("#")
    r = srgb_to_linear(int(clean[0:2], 16) / 255.0)
    g = srgb_to_linear(int(clean[2:4], 16) / 255.0)
    b = srgb_to_linear(int(clean[4:6], 16) / 255.0)
    return (r, g, b, alpha)


def make_material(spec: PbrSpec) -> bpy.types.Material:
    existing = bpy.data.materials.get(spec.name)
    if existing is not None:
        return existing
    mat = bpy.data.materials.new(name=spec.name)
    tree = mat.node_tree
    if tree is None:
        raise RuntimeError(spec.name)
    bsdf = tree.nodes.get("Principled BSDF")
    if bsdf is None:
        bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = spec.base_color
    bsdf.inputs["Metallic"].default_value = spec.metallic
    bsdf.inputs["Roughness"].default_value = spec.roughness
    if abs(spec.specular - 0.5) > 1e-4:
        bsdf.inputs["Specular IOR Level"].default_value = spec.specular
    if spec.coat_weight > 1e-4:
        bsdf.inputs["Coat Weight"].default_value = spec.coat_weight
        bsdf.inputs["Coat Roughness"].default_value = spec.coat_roughness
    if spec.anisotropic > 1e-4:
        bsdf.inputs["Anisotropic"].default_value = spec.anisotropic
    bsdf.inputs["Emission Color"].default_value = spec.emission_color
    bsdf.inputs["Emission Strength"].default_value = spec.emission_strength
    bsdf.inputs["Alpha"].default_value = spec.alpha
    if spec.alpha < 0.999:
        mat.surface_render_method = "BLENDED"
        mat.use_backface_culling = False
    else:
        mat.use_backface_culling = True
    return mat


def build_studio_palette() -> dict[str, bpy.types.Material]:
    specs = [
        PbrSpec("AnodizedSilver", hex_rgba("#d8e0ea"), metallic=0.88, roughness=0.29),
        PbrSpec("SpaceBlackMetal", hex_rgba("#222933"), metallic=0.82, roughness=0.33),
        PbrSpec("BrushedTitanium", hex_rgba("#8b96a6"), metallic=0.86, roughness=0.32),
        PbrSpec("MachinedChrome", hex_rgba("#eef3f8"), metallic=0.94, roughness=0.20),
        PbrSpec("DarkAnodized", hex_rgba("#161b23"), metallic=0.58, roughness=0.38),
        PbrSpec("FactoryWallPanel", hex_rgba("#121822"), metallic=0.44, roughness=0.48),
        PbrSpec("FactoryColumnSteel", hex_rgba("#2b3646"), metallic=0.74, roughness=0.36),
        PbrSpec("KeyboardWell", hex_rgba("#1b2028"), metallic=0.35, roughness=0.44),
        PbrSpec("KeycapMatte", hex_rgba("#111419"), metallic=0.06, roughness=0.46),
        PbrSpec(
            "KeycapRightOption",
            hex_rgba("#1f3a2c"),
            metallic=0.10,
            roughness=0.32,
            emission_color=hex_rgba("#adfaa7"),
            emission_strength=2.4,
        ),
        PbrSpec("TrackpadGlass", hex_rgba("#5b697b"), metallic=0.28, roughness=0.28),
        PbrSpec("DisplayBezel", hex_rgba("#05070a"), metallic=0.04, roughness=0.20),
        PbrSpec(
            "ScreenSurfaceMat",
            hex_rgba("#101826"),
            metallic=0.0,
            roughness=0.16,
            emission_color=hex_rgba("#bfe0ff"),
            emission_strength=1.1,
        ),
        PbrSpec(
            "ConveyorScreenGlow",
            hex_rgba("#0b1929"),
            metallic=0.05,
            roughness=0.18,
            emission_color=hex_rgba("#52b6ff"),
            emission_strength=1.65,
        ),
        PbrSpec(
            "RobotStudioWhite",
            hex_rgba("#dce4ee"),
            metallic=0.20,
            roughness=0.32,
        ),
        PbrSpec("ConduitBraided", hex_rgba("#2c3542"), metallic=0.32, roughness=0.52),
        PbrSpec("ElastomerGrip", hex_rgba("#202630"), metallic=0.04, roughness=0.70),
        PbrSpec(
            "FridayMintLED",
            hex_rgba("#adfaa7"),
            metallic=0.0,
            roughness=0.18,
            emission_color=hex_rgba("#adfaa7"),
            emission_strength=3.6,
        ),
        PbrSpec(
            "TelemetryCyanLED",
            hex_rgba("#5ce1ff"),
            metallic=0.0,
            roughness=0.18,
            emission_color=hex_rgba("#4cc9ff"),
            emission_strength=3.0,
        ),
        PbrSpec(
            "ScannerLaserMat",
            hex_rgba("#6bf5c8", alpha=0.34),
            metallic=0.0,
            roughness=0.12,
            emission_color=hex_rgba("#59f0be"),
            emission_strength=2.6,
            alpha=0.34,
        ),
        PbrSpec(
            "PencilBodyWhite",
            hex_rgba("#fafcff"),
            metallic=0.02,
            roughness=0.18,
            emission_color=hex_rgba("#ffffff"),
            emission_strength=0.22,
        ),
        PbrSpec("PencilCollarSilver", hex_rgba("#cfd6e0"), metallic=0.82, roughness=0.26),
        PbrSpec("PencilNibMatte", hex_rgba("#e3e8f0"), metallic=0.04, roughness=0.30),
        PbrSpec("StudioDeskSurface", hex_rgba("#151b24"), metallic=0.34, roughness=0.42),
        PbrSpec("StudioDeskTrim", hex_rgba("#9aa6b6"), metallic=0.82, roughness=0.32),
        PbrSpec(
            "StudioStripLight",
            hex_rgba("#8fb8e0"),
            metallic=0.08,
            roughness=0.28,
            emission_color=hex_rgba("#8ec0f0"),
            emission_strength=0.95,
        ),
    ]
    return {s.name: make_material(s) for s in specs}


def assign_material(obj: bpy.types.Object, mat: bpy.types.Material) -> None:
    mesh = obj.data
    if not isinstance(mesh, bpy.types.Mesh):
        return
    if len(mesh.materials) == 0:
        mesh.materials.append(mat)
    else:
        mesh.materials[0] = mat


def polish_mesh(
    obj: bpy.types.Object,
    bevel_width: float = 0.0,
    bevel_segments: int = 3,
    subsurf_levels: int = 0,
    smooth_angle_deg: float = 38.0,
) -> None:
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    if bevel_width > 0.0:
        bev = obj.modifiers.new(name="Bevel", type="BEVEL")
        bev.width = bevel_width
        bev.segments = bevel_segments
        bev.limit_method = "ANGLE"
        bev.angle_limit = math.radians(32.0)
        bev.harden_normals = False
    if subsurf_levels > 0:
        sub = obj.modifiers.new(name="Subsurf", type="SUBSURF")
        sub.levels = subsurf_levels
        sub.render_levels = subsurf_levels
    for mod in list(obj.modifiers):
        bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(smooth_angle_deg))
    obj.select_set(False)
