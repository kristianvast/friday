import * as THREE from "./vendor/three.module.min.js";
import { makeConveyorBeltTexture, makeFactoryFloorTexture } from "./corridor-instancer.js";

export const HALL_Z_START = 12.9;
export const HALL_Z_END = -145.5;
export const HALL_LEN = HALL_Z_START - HALL_Z_END;
export const HALL_CENTER_Z = (HALL_Z_START + HALL_Z_END) * 0.5;

const BELT_TOP = 0.68;
const LANE_X = 0.74;
const BELT_SPEED = 2.25;
const BELT_REPEAT_Y = 50;
const GATE_ZS = [6.5, -12.7, -33.5, -52.7, -71.9, -91.1, -110.3, -129.5, -140.5];
const UNITS_PER_LANE = 28;

export function buildFactoryConveyorSystem({ group, floorY, envMap, disposables }) {
  const floorTex = makeFactoryFloorTexture();
  const floorGeo = new THREE.PlaneGeometry(20, HALL_LEN);
  const floorMat = new THREE.MeshStandardMaterial({
    map: floorTex,
    color: 0x627388,
    roughness: 0.70,
    metalness: 0.22,
    envMap,
    envMapIntensity: 0.18,
  });
  const floor = new THREE.Mesh(floorGeo, floorMat);
  floor.rotation.x = -Math.PI * 0.5;
  floor.position.set(0, floorY, HALL_CENTER_Z);
  group.add(floor);

  const beltTex = makeConveyorBeltTexture();
  const bedGeo = new THREE.BoxGeometry(1.16, 0.20, HALL_LEN);
  const bedMat = new THREE.MeshStandardMaterial({ color: 0x131a24, roughness: 0.58, metalness: 0.40, envMap, envMapIntensity: 0.26 });
  const topGeo = new THREE.PlaneGeometry(1.06, HALL_LEN);
  const topMat = new THREE.MeshStandardMaterial({ map: beltTex, color: 0x8ea0b6, roughness: 0.70, metalness: 0.14 });
  const railGeo = new THREE.BoxGeometry(0.085, 0.28, HALL_LEN);
  const railMat = new THREE.MeshStandardMaterial({ color: 0x8896a8, roughness: 0.40, metalness: 0.72, envMap, envMapIntensity: 0.42 });

  for (const sx of [-LANE_X, LANE_X]) {
    const bed = new THREE.Mesh(bedGeo, bedMat);
    bed.position.set(sx, floorY + BELT_TOP - 0.11, HALL_CENTER_Z);
    const top = new THREE.Mesh(topGeo, topMat);
    top.rotation.x = -Math.PI * 0.5;
    top.position.set(sx, floorY + BELT_TOP, HALL_CENTER_Z);
    group.add(bed, top);
  }
  for (const rx of [-1.36, -0.12, 0.12, 1.36]) {
    const rail = new THREE.Mesh(railGeo, railMat);
    rail.position.set(rx, floorY + BELT_TOP - 0.04, HALL_CENTER_Z);
    group.add(rail);
  }

  const stripGeo = new THREE.BoxGeometry(0.024, 0.024, HALL_LEN);
  const cyanMat = new THREE.MeshBasicMaterial({ color: 0x4cc9ff });
  const mintMat = new THREE.MeshBasicMaterial({ color: 0x7ef5a8 });
  for (const sx of [-1.41, 1.41]) {
    const s = new THREE.Mesh(stripGeo, cyanMat);
    s.position.set(sx, floorY + BELT_TOP + 0.06, HALL_CENTER_Z);
    group.add(s);
  }
  const midStrip = new THREE.Mesh(stripGeo, mintMat);
  midStrip.position.set(0, floorY + BELT_TOP + 0.08, HALL_CENTER_Z);
  group.add(midStrip);

  const legPairs = 33;
  const legGeo = new THREE.BoxGeometry(0.16, BELT_TOP - 0.16, 0.22);
  const legInst = new THREE.InstancedMesh(legGeo, bedMat, legPairs * 2);
  legInst.frustumCulled = false;
  const dummy = new THREE.Object3D();
  let li = 0;
  for (let i = 0; i < legPairs; i++) {
    const z = HALL_Z_START - 1.5 - i * 4.8;
    for (const lx of [-1.18, 1.18]) {
      dummy.position.set(lx, floorY + (BELT_TOP - 0.16) * 0.5, z);
      dummy.updateMatrix();
      legInst.setMatrixAt(li++, dummy.matrix);
    }
  }
  legInst.instanceMatrix.needsUpdate = true;
  group.add(legInst);

  const portalZ = HALL_Z_END + 0.5;
  const wingGeo = new THREE.BoxGeometry(5.6, 8.2, 1.0);
  const lintelGeo = new THREE.BoxGeometry(20.8, 2.2, 1.0);
  const portalMat = new THREE.MeshStandardMaterial({ color: 0x101620, roughness: 0.52, metalness: 0.55, envMap, envMapIntensity: 0.30 });
  for (const px of [-7.6, 7.6]) {
    const wing = new THREE.Mesh(wingGeo, portalMat);
    wing.position.set(px, floorY + 4.1, portalZ);
    group.add(wing);
  }
  const lintel = new THREE.Mesh(lintelGeo, portalMat);
  lintel.position.set(0, floorY + 7.1, portalZ);
  const portalGlowGeo = new THREE.BoxGeometry(9.6, 0.08, 0.12);
  const portalGlow = new THREE.Mesh(portalGlowGeo, cyanMat);
  portalGlow.position.set(0, floorY + 5.98, portalZ + 0.52);

  const hoodGeo = new THREE.BoxGeometry(3.15, 1.55, 2.6);
  const hood = new THREE.Mesh(hoodGeo, portalMat);
  hood.position.set(0, floorY + 0.78, HALL_Z_END + 1.3);
  const slotGeo = new THREE.PlaneGeometry(2.85, 1.25);
  const slotMat = new THREE.MeshBasicMaterial({ color: 0x05070c });
  const slot = new THREE.Mesh(slotGeo, slotMat);
  slot.position.set(0, floorY + 0.75, HALL_Z_END + 2.62);
  group.add(lintel, portalGlow, hood, slot);

  disposables.push(
    floorTex, floorGeo, floorMat, beltTex, bedGeo, bedMat, topGeo, topMat,
    railGeo, railMat, stripGeo, cyanMat, mintMat, legGeo, legInst,
    wingGeo, lintelGeo, portalMat, portalGlowGeo, hoodGeo, slotGeo, slotMat
  );

  let gateInst = null, closedInst = null, openInst = null;
  let lastGateStart = -1, lastGateEnd = -1;
  const gateMatrices = [];
  const itemDummy = new THREE.Object3D();
  const zOrigin = HALL_Z_START - 1.2;
  const spanLen = HALL_LEN - 2.6;

  function bindModels(mkInst) {
    gateInst = mkInst("ScannerGate", GATE_ZS.length);
    for (let g = 0; g < GATE_ZS.length; g++) {
      itemDummy.position.set(0, floorY, GATE_ZS[g]);
      itemDummy.rotation.set(0, 0, 0);
      itemDummy.scale.setScalar(1);
      itemDummy.updateMatrix();
      gateMatrices.push(itemDummy.matrix.clone());
      gateInst.setAt(g, itemDummy.matrix);
    }
    gateInst.commit(GATE_ZS.length);

    closedInst = mkInst("ConveyorMacClosed", UNITS_PER_LANE);
    openInst = mkInst("ConveyorMacOpen", UNITS_PER_LANE);
  }

  function update(animClock, minZ = -Infinity, maxZ = Infinity) {
    beltTex.offset.y = -(((animClock * BELT_SPEED) / HALL_LEN) * BELT_REPEAT_Y) % 1;
    if (!closedInst || !openInst) return;

    if (gateInst) {
      let gStart = GATE_ZS.length, gEnd = -1;
      for (let g = 0; g < GATE_ZS.length; g++) {
        if (GATE_ZS[g] <= maxZ && GATE_ZS[g] >= minZ) {
          if (gStart === GATE_ZS.length) gStart = g;
          gEnd = g;
        }
      }
      if (gStart !== lastGateStart || gEnd !== lastGateEnd) {
        lastGateStart = gStart;
        lastGateEnd = gEnd;
        let gCount = 0;
        for (let g = gStart; g <= gEnd; g++) {
          gateInst.setAt(gCount++, gateMatrices[g]);
        }
        gateInst.commit(gCount);
      }
    }

    const spacing = spanLen / UNITS_PER_LANE;
    let cIdx = 0, oIdx = 0;
    for (let lane = 0; lane < 2; lane++) {
      const lx = lane === 0 ? -LANE_X : LANE_X;
      const lanePhase = lane * (spacing * 0.5);
      for (let i = 0; i < UNITS_PER_LANE; i++) {
        const travel = (i * spacing + lanePhase + animClock * BELT_SPEED) % spanLen;
        const iz = zOrigin - travel;
        if (iz < minZ || iz > maxZ) continue;
        itemDummy.position.set(lx, floorY + BELT_TOP, iz);
        itemDummy.rotation.set(0, lane === 0 ? 0.04 : -0.04, 0);
        itemDummy.scale.setScalar(1.0);
        itemDummy.updateMatrix();
        if ((i + lane) % 2 === 0) closedInst.setAt(cIdx++, itemDummy.matrix);
        else openInst.setAt(oIdx++, itemDummy.matrix);
      }
    }
    closedInst.commit(cIdx);
    openInst.commit(oIdx);
  }

  return { bindModels, update };
}
