import * as THREE from "./vendor/three.module.min.js";

export function makeFactoryFloorTexture() {
  const c = document.createElement("canvas");
  c.width = c.height = 512;
  const ctx = c.getContext("2d");
  ctx.fillStyle = "#1a2330";
  ctx.fillRect(0, 0, 512, 512);

  ctx.strokeStyle = "#0b1018";
  ctx.lineWidth = 4;
  for (let i = 0; i <= 512; i += 128) {
    ctx.beginPath();
    ctx.moveTo(i, 0);
    ctx.lineTo(i, 512);
    ctx.moveTo(0, i);
    ctx.lineTo(512, i);
    ctx.stroke();
  }

  ctx.strokeStyle = "rgba(186, 212, 242, 0.20)";
  ctx.lineWidth = 1.5;
  for (let i = 2; i <= 512; i += 128) {
    ctx.beginPath();
    ctx.moveTo(i, 0);
    ctx.lineTo(i, 512);
    ctx.moveTo(0, i);
    ctx.lineTo(512, i);
    ctx.stroke();
  }

  for (let y = 16; y < 512; y += 32) {
    for (let x = 16; x < 512; x += 32) {
      ctx.fillStyle = "#0d131c";
      ctx.beginPath();
      ctx.arc(x, y, 5.5, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = "rgba(205, 226, 250, 0.26)";
      ctx.lineWidth = 1.3;
      ctx.stroke();
    }
  }

  ctx.fillStyle = "rgba(108, 232, 168, 0.22)";
  ctx.fillRect(82, 0, 4, 512);
  ctx.fillRect(426, 0, 4, 512);

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(7, 56);
  tex.anisotropy = 4;
  return tex;
}

export function makeConveyorBeltTexture() {
  const c = document.createElement("canvas");
  c.width = 256;
  c.height = 512;
  const ctx = c.getContext("2d");
  ctx.fillStyle = "#131923";
  ctx.fillRect(0, 0, 256, 512);

  for (let y = 0; y < 512; y += 32) {
    ctx.fillStyle = "#090d13";
    ctx.fillRect(0, y, 256, 5);
    ctx.fillStyle = "#243042";
    ctx.fillRect(10, y + 5, 236, 3);
    ctx.fillStyle = "rgba(120, 224, 255, 0.35)";
    ctx.fillRect(8, y + 10, 6, 12);
    ctx.fillRect(242, y + 10, 6, 12);
  }
  ctx.fillStyle = "rgba(180, 204, 230, 0.12)";
  ctx.fillRect(126, 0, 4, 512);

  const tex = new THREE.CanvasTexture(c);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.repeat.set(1, 50);
  tex.anisotropy = 4;
  return tex;
}

const PALETTE_SIZE = 32;
const EMISSIVE_SCALE = 4.0;

export function createCorridorPalette(envMap, disposables) {
  const albedoData = new Uint8Array(PALETTE_SIZE * 4);
  const mrData = new Uint8Array(PALETTE_SIZE * 4);
  const emissiveData = new Uint8Array(PALETTE_SIZE * 4);
  let count = 0;

  const mkTex = (data, colorSpace) => {
    const tex = new THREE.DataTexture(data, PALETTE_SIZE, 1, THREE.RGBAFormat);
    tex.colorSpace = colorSpace;
    tex.minFilter = THREE.NearestFilter;
    tex.magFilter = THREE.NearestFilter;
    tex.generateMipmaps = false;
    tex.needsUpdate = true;
    disposables.push(tex);
    return tex;
  };

  const albedoTex = mkTex(albedoData, THREE.SRGBColorSpace);
  const mrTex = mkTex(mrData, THREE.NoColorSpace);
  const emissiveTex = mkTex(emissiveData, THREE.NoColorSpace);

  const sharedMat = new THREE.MeshStandardMaterial({
    color: 0xffffff,
    map: albedoTex,
    roughness: 1.0,
    metalness: 1.0,
    roughnessMap: mrTex,
    metalnessMap: mrTex,
    emissive: 0xffffff,
    emissiveMap: emissiveTex,
    emissiveIntensity: EMISSIVE_SCALE,
    side: THREE.FrontSide,
    envMap: envMap || null,
    envMapIntensity: 0.48,
  });
  disposables.push(sharedMat);

  const slotCache = new Map();
  const srgb = { r: 0, g: 0, b: 0 };
  const byte = (v) => Math.max(0, Math.min(255, Math.round(v * 255)));

  function addEntry(srcMat, matHook) {
    const tmp = {
      name: srcMat.name || "",
      color: srcMat.color ? srcMat.color.clone() : new THREE.Color(0xffffff),
      metalness: srcMat.metalness ?? 0,
      roughness: srcMat.roughness ?? 0.5,
      emissive: srcMat.emissive ? srcMat.emissive.clone() : new THREE.Color(0x000000),
      emissiveIntensity: srcMat.emissiveIntensity ?? 1,
      envMapIntensity: 0.48,
    };
    if (matHook) matHook(tmp);
    tmp.color.getRGB(srgb, THREE.SRGBColorSpace);

    const key = [
      byte(srgb.r), byte(srgb.g), byte(srgb.b),
      byte(tmp.roughness), byte(tmp.metalness),
      byte((tmp.emissive.r * tmp.emissiveIntensity) / EMISSIVE_SCALE),
      byte((tmp.emissive.g * tmp.emissiveIntensity) / EMISSIVE_SCALE),
      byte((tmp.emissive.b * tmp.emissiveIntensity) / EMISSIVE_SCALE),
    ].join(",");

    if (slotCache.has(key)) return slotCache.get(key);
    const idx = Math.min(count++, PALETTE_SIZE - 1);
    const o = idx * 4;
    albedoData[o] = byte(srgb.r);
    albedoData[o + 1] = byte(srgb.g);
    albedoData[o + 2] = byte(srgb.b);
    albedoData[o + 3] = 255;

    mrData[o] = 0;
    mrData[o + 1] = byte(tmp.roughness);
    mrData[o + 2] = byte(tmp.metalness);
    mrData[o + 3] = 255;

    emissiveData[o] = byte((tmp.emissive.r * tmp.emissiveIntensity) / EMISSIVE_SCALE);
    emissiveData[o + 1] = byte((tmp.emissive.g * tmp.emissiveIntensity) / EMISSIVE_SCALE);
    emissiveData[o + 2] = byte((tmp.emissive.b * tmp.emissiveIntensity) / EMISSIVE_SCALE);
    emissiveData[o + 3] = 255;

    albedoTex.needsUpdate = true;
    mrTex.needsUpdate = true;
    emissiveTex.needsUpdate = true;
    slotCache.set(key, idx);
    return idx;
  }

  function materialWithEnv(envIntensity) {
    if (envIntensity === undefined || Math.abs(envIntensity - sharedMat.envMapIntensity) < 0.01) {
      return sharedMat;
    }
    const m = sharedMat.clone();
    m.envMapIntensity = envIntensity;
    disposables.push(m);
    return m;
  }

  return { addEntry, materialWithEnv };
}

function mergeBakedGeometries(parts) {
  let totalVerts = 0;
  let totalIndices = 0;
  for (let i = 0; i < parts.length; i++) {
    const g = parts[i];
    totalVerts += g.attributes.position.count;
    totalIndices += g.index ? g.index.count : g.attributes.position.count;
  }

  const pos = new Float32Array(totalVerts * 3);
  const norm = new Float32Array(totalVerts * 3);
  const uv = new Float32Array(totalVerts * 2);
  const indices = totalVerts > 65535 ? new Uint32Array(totalIndices) : new Uint16Array(totalIndices);

  let vOff = 0;
  let iOff = 0;
  for (let i = 0; i < parts.length; i++) {
    const g = parts[i];
    const pAttr = g.attributes.position;
    const nAttr = g.attributes.normal;
    const uAttr = g.attributes.uv;
    const vCount = pAttr.count;

    pos.set(pAttr.array, vOff * 3);
    if (nAttr) norm.set(nAttr.array, vOff * 3);
    if (uAttr) uv.set(uAttr.array, vOff * 2);

    if (g.index) {
      const idxArr = g.index.array;
      for (let k = 0; k < idxArr.length; k++) indices[iOff + k] = idxArr[k] + vOff;
      iOff += idxArr.length;
    } else {
      for (let k = 0; k < vCount; k++) indices[iOff + k] = vOff + k;
      iOff += vCount;
    }
    vOff += vCount;
    g.dispose();
  }

  const merged = new THREE.BufferGeometry();
  merged.setAttribute("position", new THREE.BufferAttribute(pos, 3));
  merged.setAttribute("normal", new THREE.BufferAttribute(norm, 3));
  merged.setAttribute("uv", new THREE.BufferAttribute(uv, 2));
  merged.setIndex(new THREE.BufferAttribute(indices, 1));
  return merged;
}

export function buildMultiPrimitiveInstancer(templateObj, count, envMap, targetGroup, disposables, matHook, palette, envIntensity) {
  const templates = Array.isArray(templateObj) ? templateObj : [templateObj];
  const opaqueParts = [];
  const transparentEntries = [];

  for (let t = 0; t < templates.length; t++) {
    const root = templates[t];
    if (!root) continue;
    root.updateWorldMatrix(true, true);
    root.traverse((child) => {
      if (!child.isMesh) return;
      const srcMat = child.material;
      if (srcMat.name === "ScannerLaserMat") {
        const col = srcMat.emissive.clone().multiplyScalar(srcMat.emissiveIntensity || 1);
        const mat = new THREE.MeshBasicMaterial({
          name: srcMat.name,
          color: col,
          transparent: true,
          opacity: 0.38,
          depthWrite: false,
          side: THREE.DoubleSide,
          fog: true,
        });
        const inst = new THREE.InstancedMesh(child.geometry, mat, count);
        inst.frustumCulled = false;
        targetGroup.add(inst);
        disposables.push(child.geometry, mat, inst);
        transparentEntries.push({ inst, localOffset: child.matrixWorld.clone() });
        return;
      }

      const slot = palette.addEntry(srcMat, matHook);
      const u = (slot + 0.5) / PALETTE_SIZE;
      const baked = child.geometry.clone();
      baked.applyMatrix4(child.matrixWorld);
      const vCount = baked.attributes.position.count;
      const uvArr = new Float32Array(vCount * 2);
      for (let k = 0; k < vCount; k++) {
        uvArr[k * 2] = u;
        uvArr[k * 2 + 1] = 0.5;
      }
      baked.setAttribute("uv", new THREE.BufferAttribute(uvArr, 2));
      opaqueParts.push(baked);
    });
  }

  const entries = [];
  if (opaqueParts.length > 0) {
    const mergedGeo = mergeBakedGeometries(opaqueParts);
    const mat = palette.materialWithEnv(envIntensity);
    const inst = new THREE.InstancedMesh(mergedGeo, mat, count);
    inst.frustumCulled = false;
    targetGroup.add(inst);
    disposables.push(mergedGeo, inst);
    entries.push({ inst, localOffset: null });
  }
  for (let i = 0; i < transparentEntries.length; i++) entries.push(transparentEntries[i]);

  const scratch = new THREE.Matrix4();
  return {
    setAt(index, worldMatrix) {
      for (let i = 0; i < entries.length; i++) {
        const e = entries[i];
        if (e.localOffset) {
          scratch.multiplyMatrices(worldMatrix, e.localOffset);
          e.inst.setMatrixAt(index, scratch);
        } else {
          e.inst.setMatrixAt(index, worldMatrix);
        }
      }
    },
    commit(visibleCount = count) {
      const n = Math.max(0, Math.min(visibleCount, count));
      for (let i = 0; i < entries.length; i++) {
        const inst = entries[i].inst;
        inst.count = n;
        if (n > 0) {
          inst.instanceMatrix.clearUpdateRanges();
          inst.instanceMatrix.addUpdateRange(0, n * 16);
          inst.instanceMatrix.needsUpdate = true;
        }
      }
    },
  };
}
