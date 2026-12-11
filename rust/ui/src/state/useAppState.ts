import { listen } from "@tauri-apps/api/event";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  DEFAULT_APP_STATE,
  parseAppState,
  type AppState,
  type DropAction,
  type DropChatKind,
  type PromptSubmission,
} from "./appState";
import {
  applyDemoChatReply,
  applyDemoChatSend,
  applyDemoCreateProject,
  applyDemoRemovePrompt,
  useDemoAudioSimulation,
} from "./demoActions";
import { parseDemoQuery } from "./demoParams";
import {
  emitOutbound,
  isTauriRuntime,
  type IslandInboundCommand,
} from "./outbound";

export interface AppStateHandle {
  readonly state: AppState;
  readonly isTauri: boolean;
  readonly forcedHover: boolean;
  readonly forcedHoverAction: DropAction | null;
  readonly forcedCompose: boolean;
  readonly forcedComposeForPrompt: boolean;
  readonly initialDraft: string;
  readonly forceBriefError: boolean;
  readonly demoEdge?: "left" | "right" | "top";
  readonly demoFraction?: number;
  readonly demoOrb: boolean;
  readonly demoCheer: boolean;
  readonly demoSquash?: number;
  readonly demoHoop: boolean;
  readonly inboundCommand: IslandInboundCommand | null;
  readonly clearInboundCommand: () => void;
  readonly dismissNudge: () => void;
  readonly setDropChatKind: (kind: DropChatKind | null) => void;
  readonly setProjectPickerOpen: (open: boolean) => void;
  readonly sendFromDrop: (text: string) => void;
  readonly pickProject: (path: string) => void;
  readonly createProject: (name: string) => void;
  readonly refreshProjects: () => void;
  readonly newChat: () => void;
  readonly openChatWindow: () => void;
  readonly submitPrompt: (submission: PromptSubmission) => void;
  readonly dismissPrompt: (id: string) => void;
  readonly markPromptInteracted: (id: string) => void;
  readonly leavePromptUnread: (id: string) => void;
  readonly resetComposerStateOnOpen: () => void;
}

export { isTauriRuntime } from "./outbound";

export function useAppState(): AppStateHandle {
  const tauri = useMemo(() => isTauriRuntime(), []);
  const demo = useMemo(
    () => (tauri ? null : parseDemoQuery(window.location.search)),
    [tauri],
  );

  const [state, setState] = useState<AppState>(() =>
    demo ? demo.state : DEFAULT_APP_STATE,
  );
  const [inboundCommand, setInboundCommand] =
    useState<IslandInboundCommand | null>(null);

  const stateRef = useRef(state);
  stateRef.current = state;
  const pendingProjectMsgRef = useRef<string | null>(null);
  const replyTimerRef = useRef<number | null>(null);

  useEffect(() => {
    if (!tauri) return;
    let active = true;
    const unlisteners: Array<() => void> = [];

    void listen<unknown>("app-state", (event) => {
      if (active) setState((prev) => parseAppState(event.payload, prev));
    }).then((fn) => (active ? unlisteners.push(fn) : fn()));

    void listen<IslandInboundCommand>("island-command", (event) => {
      if (active && event.payload && typeof event.payload.type === "string") {
        setInboundCommand(event.payload);
      }
    }).then((fn) => (active ? unlisteners.push(fn) : fn()));

    return () => {
      active = false;
      for (const fn of unlisteners) fn();
    };
  }, [tauri]);

  useDemoAudioSimulation(!tauri, demo, setState);

  useEffect(
    () => () => {
      if (replyTimerRef.current !== null) window.clearTimeout(replyTimerRef.current);
    },
    [],
  );

  const clearInboundCommand = useCallback(() => setInboundCommand(null), []);

  const dismissNudge = useCallback(() => {
    setState((prev) => (prev.nudge === "" ? prev : { ...prev, nudge: "" }));
    emitOutbound({ event: "island-dismiss-nudge", payload: {} });
  }, []);

  const setDropChatKind = useCallback((kind: DropChatKind | null) => {
    setState((prev) =>
      prev.dropChatKind === kind ? prev : { ...prev, dropChatKind: kind },
    );
    emitOutbound({ event: "drop-chat-kind-changed", payload: { kind } });
  }, []);

  const setProjectPickerOpen = useCallback((open: boolean) => {
    if (!open) pendingProjectMsgRef.current = null;
    setState((prev) =>
      prev.projectPickerOpen === open
        ? prev
        : { ...prev, projectPickerOpen: open },
    );
  }, []);

  const refreshProjects = useCallback(() => {
    emitOutbound({ event: "drop-projects-refresh", payload: {} });
  }, []);

  const dispatchChatSend = useCallback(
    (text: string, kind: DropChatKind | null, projectPath: string | null) => {
      emitOutbound({
        event: "drop-chat-send",
        payload: { text, kind, projectPath },
      });
      if (tauri) return;
      setState((prev) => applyDemoChatSend(prev, text));
      if (replyTimerRef.current !== null) window.clearTimeout(replyTimerRef.current);
      replyTimerRef.current = window.setTimeout(() => {
        replyTimerRef.current = null;
        setState(applyDemoChatReply);
      }, 1200);
    },
    [tauri],
  );

  const sendFromDrop = useCallback(
    (text: string) => {
      const current = stateRef.current;
      if (current.dropChatKind !== null && current.dropProjectPath === null) {
        pendingProjectMsgRef.current = text;
        setState((prev) => ({ ...prev, projectPickerOpen: true }));
        emitOutbound({ event: "drop-projects-refresh", payload: {} });
        return;
      }
      dispatchChatSend(text, current.dropChatKind, current.dropProjectPath);
    },
    [dispatchChatSend],
  );

  const pickProject = useCallback(
    (path: string) => {
      setState((prev) => ({
        ...prev,
        dropProjectPath: path,
        projectPickerOpen: false,
      }));
      emitOutbound({ event: "drop-project-pick", payload: { path } });
      const pending = pendingProjectMsgRef.current;
      if (pending) {
        pendingProjectMsgRef.current = null;
        dispatchChatSend(pending, stateRef.current.dropChatKind, path);
      }
    },
    [dispatchChatSend],
  );

  const createProject = useCallback(
    (name: string) => {
      const trimmed = name.trim();
      if (!trimmed) return;
      emitOutbound({ event: "drop-project-create", payload: { name: trimmed } });
      if (tauri) {
        setState((prev) => ({ ...prev, projectPickerOpen: false }));
        return;
      }
      let createdPath = `~/projects/${trimmed}`;
      setState((prev) => {
        const res = applyDemoCreateProject(prev, trimmed);
        createdPath = res.path;
        return res.next;
      });
      const pending = pendingProjectMsgRef.current;
      if (pending) {
        pendingProjectMsgRef.current = null;
        dispatchChatSend(pending, stateRef.current.dropChatKind, createdPath);
      }
    },
    [tauri, dispatchChatSend],
  );

  const newChat = useCallback(() => {
    emitOutbound({ event: "drop-chat-new", payload: {} });
    if (tauri) return;
    if (replyTimerRef.current !== null) window.clearTimeout(replyTimerRef.current);
    setState((prev) => ({
      ...prev,
      chat: [],
      chatReplying: false,
      chatStreaming: false,
      chatAction: "",
    }));
  }, [tauri]);

  const openChatWindow = useCallback(() => {
    emitOutbound({ event: "drop-chat-open-window", payload: {} });
  }, []);

  const submitPrompt = useCallback(
    (submission: PromptSubmission) => {
      emitOutbound({ event: "drop-prompt-submit", payload: submission });
      if (!tauri) setState((prev) => applyDemoRemovePrompt(prev, submission.itemID));
    },
    [tauri],
  );

  const dismissPrompt = useCallback(
    (id: string) => {
      emitOutbound({ event: "drop-prompt-dismiss", payload: { id } });
      if (!tauri) setState((prev) => applyDemoRemovePrompt(prev, id));
    },
    [tauri],
  );

  const markPromptInteracted = useCallback((id: string) => {
    emitOutbound({ event: "drop-prompt-interact", payload: { id } });
  }, []);

  const leavePromptUnread = useCallback((id: string) => {
    emitOutbound({ event: "drop-prompt-leave-unread", payload: { id } });
  }, []);

  const resetComposerStateOnOpen = useCallback(() => {
    pendingProjectMsgRef.current = null;
    setState((prev) => ({ ...prev, dropChatKind: null, projectPickerOpen: false }));
    emitOutbound({ event: "drop-projects-refresh", payload: {} });
  }, []);

  return {
    state,
    isTauri: tauri,
    forcedHover: demo?.forcedHover ?? false,
    forcedHoverAction: demo?.forcedHoverAction ?? null,
    forcedCompose: demo?.forcedCompose ?? false,
    forcedComposeForPrompt: demo?.forcedComposeForPrompt ?? false,
    initialDraft: demo?.initialDraft ?? "",
    forceBriefError: demo?.forceBriefError ?? false,
    demoEdge: demo?.edge,
    demoFraction: demo?.fraction,
    demoOrb: demo?.forceOrb ?? false,
    demoCheer: demo?.forceCheer ?? false,
    demoSquash: demo?.forceSquash,
    demoHoop: demo?.forceHoop ?? false,
    inboundCommand,
    clearInboundCommand,
    dismissNudge,
    setDropChatKind,
    setProjectPickerOpen,
    sendFromDrop,
    pickProject,
    createProject,
    refreshProjects,
    newChat,
    openChatWindow,
    submitPrompt,
    dismissPrompt,
    markPromptInteracted,
    leavePromptUnread,
    resetComposerStateOnOpen,
  };
}
