import { emit, listen } from "@tauri-apps/api/event";
import { useEffect, useState } from "react";
import { isTauriRuntime } from "../state/outbound";
import { HoopCanvas, type HoopWireState } from "./HoopCanvas";

export function HoopOverlay() {
  const [wire, setWire] = useState<HoopWireState | null>(null);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    let active = true;
    const unlisten = listen<HoopWireState>("hoop-state", (event) => {
      if (active && event.payload) setWire(event.payload);
    });
    void emit("hoop-ready", {});
    return () => {
      active = false;
      void unlisten.then((fn) => fn());
    };
  }, []);

  if (!wire) return null;
  return <HoopCanvas state={wire} />;
}
