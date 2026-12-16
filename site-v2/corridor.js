import * as THREE from "./vendor/three.module.min.js";
import { GLTFLoader } from "./vendor/gltf-loader.min.js";
import { RoomEnvironment } from "./vendor/room-environment.min.js";
import { HALL_Z_END, HALL_Z_START, buildFactoryConveyorSystem } from "./corridor-conveyor.js";
import { buildMultiPrimitiveInstancer, createCorridorPalette } from "./corridor-instancer.js";
import { createCorridorScreens } from "./corridor-screens.js";

const ROWS = 28;
const STATION_COUNT = ROWS * 2;
const BAY_COUNT = 33;
const BAY_SPACING = 4.80;
const BAY_Z_START = 10.5;
const ROW_Z_START = 10.5;
const ROW_SPACING = 4.80;
const RACK_ROWS = 14;
const RACK_COUNT = RACK_ROWS * 2;
const FLOOR_Y = -3.20;
const VISIBLE_BEHIND = 8.0;
const VISIBLE_AHEAD = 112.0;

const LAYOUT_DESKTOP = { x: 3.12, scale: 1.0, outwardYaw: 0.19, rackX: 6.22, rackScale: 1.0, bayScaleX: 1.0, bayScaleY: 1.0 };
const LAYOUT_PORTRAIT = { x: 1.98, scale: 0.64, outwardYaw: 0.15, rackX: 4.18, rackScale: 0.68, bayScaleX: 0.66, bayScaleY: 0.80 };

const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);

export function buildCorridorSection(renderer, disposables, onReady) {
  const group = new THREE.Group();
  group.position.set(0, 0, -56);

  const pmrem = new THREE.PMREMGenerator(renderer);
  const roomScene = new RoomEnvironment();
  const envRT = pmrem.fromScene(roomScene, 0.04);
  const envMap = envRT.texture;
  pmrem.dispose();
  roomScene.traverse((o) => {
    if (o.geometry) o.geometry.dispose();
    if (o.material) o.material.dispose();
  });
  disposables.push(envRT);

  const conveyor = buildFactoryConveyorSystem({ group, floorY: FLOOR_Y, envMap, disposables });

  const hemi = new THREE.HemisphereLight(0xeaf2ff, 0x182232, 0.92);
  const keyWarm = new THREE.DirectionalLight(0xfff6ec, 1.12);
  keyWarm.position.set(-4.0, 12.0, 10.0);
  const rimCool = new THREE.DirectionalLight(0xb4d8ff, 0.92);
  rimCool.position.set(4.5, 11.0, -8.0);
  const bayLights = [
    new THREE.PointLight(0xf4f8ff, 16.5, 30, 1.2),
    new THREE.PointLight(0xcce4ff, 14.0, 36, 1.2),
    new THREE.PointLight(0x6be8b4, 5.5, 20, 1.35),
  ];
  group.add(hemi, keyWarm, rimCool, ...bayLights);

  const screenBank = createCorridorScreens(disposables);
  const rigRoot = new THREE.Group();

  let meta = { loopSeconds: 6.0, clips: null };
  const profileRigs = [];
  const stations = [];
  const bayMatrices = [];
  const rackMatrices = [];
  let screenInsts = [];
  let staticInst = null, linkInstancers = null, loaded = false, lastPortrait = null;
  let lastRowStart = -1, lastRowEnd = -1;
  let lastBayStart = -1, lastBayEnd = -1;
  let lastRackStart = -1, lastRackEnd = -1;
  const scratchMat = new THREE.Matrix4();

  function applyStationLayout(isPortrait) {
    if (!loaded || !staticInst) return;
    lastPortrait = isPortrait;
    const cfg = isPortrait ? LAYOUT_PORTRAIT : LAYOUT_DESKTOP;
    const dummy = new THREE.Object3D();

    for (let b = 0; b < BAY_COUNT; b++) {
      dummy.position.set(0, FLOOR_Y, BAY_Z_START - b * BAY_SPACING);
      dummy.rotation.set(0, 0, 0);
      dummy.scale.set(cfg.bayScaleX, cfg.bayScaleY, 1.0);
      dummy.updateMatrix();
      if (!bayMatrices[b]) bayMatrices[b] = new THREE.Matrix4();
      bayMatrices[b].copy(dummy.matrix);
    }

    let rk = 0;
    for (let r = 0; r < RACK_ROWS; r++) {
      const z = ROW_Z_START - ROW_SPACING * 0.5 - r * (ROW_SPACING * 2);
      for (const side of [-1, 1]) {
        dummy.position.set(side * cfg.rackX, FLOOR_Y, z);
        dummy.rotation.set(0, -side * Math.PI * 0.5, 0);
        dummy.scale.setScalar(cfg.rackScale);
        dummy.updateMatrix();
        if (!rackMatrices[rk]) rackMatrices[rk] = new THREE.Matrix4();
        rackMatrices[rk].copy(dummy.matrix);
        rk++;
      }
    }

    for (let i = 0; i < stations.length; i++) {
      const st = stations[i];
      dummy.position.set(st.side * cfg.x, FLOOR_Y, st.z);
      dummy.rotation.set(0, st.side * cfg.outwardYaw, 0);
      dummy.scale.setScalar(cfg.scale);
      dummy.updateMatrix();
      st.anchorMatrix.copy(dummy.matrix);
      st.baseMatrix.multiplyMatrices(st.anchorMatrix, profileRigs[st.profIdx].base.matrixWorld);
    }

    lastRowStart = lastRowEnd = -1;
    lastBayStart = lastBayEnd = -1;
    lastRackStart = lastRackEnd = -1;
  }

  const ready = Promise.all([
    new GLTFLoader().loadAsync(new URL("./models/friday-corridor.glb", import.meta.url).href),
    fetch(new URL("./models/friday-corridor-meta.json", import.meta.url).href).then((r) => (r.ok ? r.json() : meta)),
  ])
    .then(([gltf, metaJson]) => {
      meta = metaJson || meta;
      const byName = new Map();
      gltf.scene.traverse((obj) => {
        if (obj.name) byName.set(obj.name, obj);
        if (obj.isMesh) disposables.push(obj.geometry, obj.material);
      });

      const palette = createCorridorPalette(envMap, disposables);
      const tuneDesk = (m) => {
        if (m.name === "FridayMintLED") return;
        const isTrim = m.name === "StudioDeskTrim";
        m.color.setHex(isTrim ? 0x323f50 : 0x0d121a);
        m.metalness = isTrim ? 0.42 : 0.10;
        m.roughness = isTrim ? 0.52 : 0.90;
      };
      const tuneMac = (m) => {
        if (m.name === "AnodizedSilver") {
          m.color.setHex(0x8a97a8);
          m.roughness = 0.42;
        }
      };
      const tunePlinth = (m) => {
        if (m.name === "BrushedTitanium") {
          m.color.setHex(0x3a4656);
          m.roughness = 0.50;
        }
      };
      const mkInst = (name, n, hook, envInt) => {
        const src = Array.isArray(name) ? name.map((nm) => byName.get(nm)) : byName.get(name);
        return buildMultiPrimitiveInstancer(src, n, envMap, group, disposables, hook, palette, envInt);
      };
      staticInst = {
        desk: mkInst("StationDesk", STATION_COUNT, tuneDesk, 0.08),
        mac: mkInst("MacBookAir", STATION_COUNT, tuneMac, 0.36),
        base: mkInst("ArmLink0_Base", STATION_COUNT, tunePlinth, 0.28),
        gantry: mkInst("CorridorGantryBay", BAY_COUNT),
        rack: mkInst("TelemetryRack", RACK_COUNT),
      };
      conveyor.bindModels(mkInst);
      linkInstancers = {
        turret: mkInst("ArmLink1_Turret", STATION_COUNT),
        upper: mkInst("ArmLink2_Upper", STATION_COUNT),
        forearm: mkInst("ArmLink3_Forearm", STATION_COUNT),
        wristPencil: mkInst(["ArmLink4_WristChuck", "ApplePencil"], STATION_COUNT),
      };

      let screenGeo = null;
      byName.get("MacScreenSurface").traverse((c) => { if (c.isMesh && !screenGeo) screenGeo = c.geometry; });
      const clipMap = new Map(gltf.animations.map((a) => [a.name, a]));
      const rigTemplateR = byName.get("RigR_Base"), rigTemplateL = byName.get("RigL_Base");
      const maxPerProfile = Math.ceil(ROWS / 4);

      for (let pIdx = 0; pIdx < screenBank.profiles.length; pIdx++) {
        const prof = screenBank.profiles[pIdx];
        const isRight = prof.clip.startsWith("R_");
        const prefix = isRight ? "RigR" : "RigL";
        const rigClone = (isRight ? rigTemplateR : rigTemplateL).clone(true);
        rigRoot.add(rigClone);
        rigClone.updateMatrixWorld(true);

        const mixer = new THREE.AnimationMixer(rigClone);
        const clip = clipMap.get(prof.clip);
        if (clip) mixer.clipAction(clip).play();
        profileRigs.push({
          base: rigClone,
          mixer,
          turret: rigClone.getObjectByName(`${prefix}_Turret`),
          upper: rigClone.getObjectByName(`${prefix}_Upper`),
          forearm: rigClone.getObjectByName(`${prefix}_Forearm`),
          wrist: rigClone.getObjectByName(`${prefix}_Wrist`),
          phaseSeconds: prof.phase * (meta.loopSeconds || 6.0),
        });

        if (screenGeo) {
          const inst = new THREE.InstancedMesh(screenGeo, screenBank.screens[pIdx].material, maxPerProfile);
          inst.frustumCulled = false;
          group.add(inst);
          disposables.push(inst);
          screenInsts.push(inst);
        }
      }

      const rightProfiles = [0, 2, 4, 6], leftProfiles = [1, 3, 5, 7];
      for (let r = 0; r < ROWS; r++) {
        const z = ROW_Z_START - r * ROW_SPACING;
        for (const side of [-1, 1]) {
          const profIdx = (side > 0 ? rightProfiles : leftProfiles)[r % 4];
          stations.push({
            row: r,
            side,
            z,
            profIdx,
            anchorMatrix: new THREE.Matrix4(),
            baseMatrix: new THREE.Matrix4(),
          });
        }
      }

      disposables.push({ dispose() { for (const pr of profileRigs) pr.mixer.uncacheRoot(pr.base); } });
      loaded = true;
      applyStationLayout(false);
      update(0, -16, false, 1.6);
      if (onReady) onReady();
    })
    .catch((err) => console.error("Corridor GLB load failed:", err));

  const screenCounts = new Int32Array(8);

  function update(t, camLocalZ, isReduced = false, aspect = 1.6) {
    const isPortrait = aspect < 0.85;
    if (loaded && isPortrait !== lastPortrait) applyStationLayout(isPortrait);

    const lz = clamp(camLocalZ - 6.0, HALL_Z_END + 10, HALL_Z_START - 2);
    bayLights[0].position.set(0.0, 3.3, lz + 1.5);
    bayLights[1].position.set(0.0, 3.1, lz - 15.0);
    bayLights[2].position.set(0.0, -1.5, lz - 6.0);
    if (!loaded || !linkInstancers) return;

    const maxZ = camLocalZ + VISIBLE_BEHIND;
    const minZ = camLocalZ - VISIBLE_AHEAD;

    const loopDur = meta.loopSeconds || 6.0;
    const animClock = isReduced ? 0.55 : t;
    conveyor.update(animClock, minZ, maxZ);
    screenBank.update(animClock, loopDur, meta.clips, isReduced);

    const bayStart = clamp(Math.floor((BAY_Z_START - maxZ) / BAY_SPACING), 0, BAY_COUNT);
    const bayEnd = clamp(Math.ceil((BAY_Z_START - minZ) / BAY_SPACING), -1, BAY_COUNT - 1);
    if (bayStart !== lastBayStart || bayEnd !== lastBayEnd) {
      lastBayStart = bayStart;
      lastBayEnd = bayEnd;
      let bc = 0;
      for (let b = bayStart; b <= bayEnd; b++) staticInst.gantry.setAt(bc++, bayMatrices[b]);
      staticInst.gantry.commit(bc);
    }

    const rackSpacing = ROW_SPACING * 2;
    const rackZ0 = ROW_Z_START - ROW_SPACING * 0.5;
    const rackStart = clamp(Math.floor((rackZ0 - maxZ) / rackSpacing), 0, RACK_ROWS);
    const rackEnd = clamp(Math.ceil((rackZ0 - minZ) / rackSpacing), -1, RACK_ROWS - 1);
    if (rackStart !== lastRackStart || rackEnd !== lastRackEnd) {
      lastRackStart = rackStart;
      lastRackEnd = rackEnd;
      let rc = 0;
      for (let r = rackStart; r <= rackEnd; r++) {
        staticInst.rack.setAt(rc++, rackMatrices[r * 2]);
        staticInst.rack.setAt(rc++, rackMatrices[r * 2 + 1]);
      }
      staticInst.rack.commit(rc);
    }

    const rowStart = clamp(Math.floor((ROW_Z_START - maxZ) / ROW_SPACING), 0, ROWS);
    const rowEnd = clamp(Math.ceil((ROW_Z_START - minZ) / ROW_SPACING), -1, ROWS - 1);
    const stStart = rowStart * 2;
    const stEnd = Math.min(stations.length - 1, rowEnd * 2 + 1);

    if (rowStart !== lastRowStart || rowEnd !== lastRowEnd) {
      lastRowStart = rowStart;
      lastRowEnd = rowEnd;
      screenCounts.fill(0);
      let sc = 0;
      for (let i = stStart; i <= stEnd; i++) {
        const st = stations[i];
        staticInst.desk.setAt(sc, st.anchorMatrix);
        staticInst.mac.setAt(sc, st.anchorMatrix);
        staticInst.base.setAt(sc, st.baseMatrix);
        sc++;
        if (screenInsts[st.profIdx]) {
          screenInsts[st.profIdx].setMatrixAt(screenCounts[st.profIdx]++, st.anchorMatrix);
        }
      }
      staticInst.desk.commit(sc);
      staticInst.mac.commit(sc);
      staticInst.base.commit(sc);
      for (let p = 0; p < screenInsts.length; p++) {
        const inst = screenInsts[p];
        const cnt = screenCounts[p];
        inst.count = cnt;
        if (cnt > 0) {
          inst.instanceMatrix.clearUpdateRanges();
          inst.instanceMatrix.addUpdateRange(0, cnt * 16);
          inst.instanceMatrix.needsUpdate = true;
        }
      }
    }

    for (let p = 0; p < profileRigs.length; p++) {
      const pr = profileRigs[p];
      pr.mixer.setTime((animClock + pr.phaseSeconds) % loopDur);
      pr.base.updateMatrixWorld(true);
    }

    let ac = 0;
    for (let i = stStart; i <= stEnd; i++) {
      const st = stations[i];
      const pr = profileRigs[st.profIdx];
      const am = st.anchorMatrix;

      scratchMat.multiplyMatrices(am, pr.turret.matrixWorld);
      linkInstancers.turret.setAt(ac, scratchMat);
      scratchMat.multiplyMatrices(am, pr.upper.matrixWorld);
      linkInstancers.upper.setAt(ac, scratchMat);
      scratchMat.multiplyMatrices(am, pr.forearm.matrixWorld);
      linkInstancers.forearm.setAt(ac, scratchMat);
      scratchMat.multiplyMatrices(am, pr.wrist.matrixWorld);
      linkInstancers.wristPencil.setAt(ac, scratchMat);
      ac++;
    }
    linkInstancers.turret.commit(ac);
    linkInstancers.upper.commit(ac);
    linkInstancers.forearm.commit(ac);
    linkInstancers.wristPencil.commit(ac);
  }

  return { group, update, ready };
}
