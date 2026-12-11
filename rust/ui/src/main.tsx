import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import "./styles/tokens.css";
import "./styles/island.css";
import "./styles/hover.css";
import "./styles/nudge.css";
import "./styles/drop.css";
import "./styles/chat.css";
import "./styles/writer.css";
import "./styles/onboarding.css";
import "./styles/dashboard.css";
import "./styles/dashboard-controls.css";
import { ChatWindow } from "./chat/ChatWindow";
import { DashboardApp } from "./dashboard/DashboardApp";
import { CursorHalo } from "./face/CursorHalo";
import { HoopOverlay } from "./hoop/HoopOverlay";
import { InkOverlay } from "./ink/InkOverlay";
import { Island } from "./island/Island";
import { LassoOverlay } from "./lasso/LassoOverlay";
import { OnboardingWindow } from "./onboarding/OnboardingWindow";
import { FieldFaceOverlay } from "./writer/FieldFaceOverlay";
import { WriterOverlay } from "./writer/WriterOverlay";

const view =
  typeof window !== "undefined"
    ? new URLSearchParams(window.location.search).get("view")
    : null;

const root = document.getElementById("root");
if (root) {
  const content =
    view === "chat" ? (
      <ChatWindow />
    ) : view === "hoop" ? (
      <HoopOverlay />
    ) : view === "ink" ? (
      <InkOverlay />
    ) : view === "lasso" ? (
      <LassoOverlay />
    ) : view === "cursor-halo" ? (
      <CursorHalo />
    ) : view === "writer" ? (
      <WriterOverlay />
    ) : view === "field-face" ? (
      <FieldFaceOverlay />
    ) : view === "onboarding" ? (
      <OnboardingWindow />
    ) : view === "dashboard" ? (
      <DashboardApp />
    ) : (
      <Island />
    );
  createRoot(root).render(<StrictMode>{content}</StrictMode>);
}
