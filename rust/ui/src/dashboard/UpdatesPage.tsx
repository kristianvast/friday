import { useEffect, useState } from "react";
import { dashboardInvokeSafe, openExternalUrl } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
} from "./components";
import type { UpdatesSnapshot } from "./typesSystem";

const DEFAULT_UPDATES: UpdatesSnapshot = {
  version: "0.1.0",
  channel: "release",
  shortCommit: "",
  lastChecked: null,
  statusMessage: "",
  errorMessage: null,
  hasActionableUpdate: false,
  available: null,
  githubUsername: "",
  claPhrase: "I have read the CLA Document and I hereby sign the CLA",
  repoUrl: "https://github.com/kristianvast/friday",
};

export function UpdatesPage({
  onHasUpdateChange,
  initialData,
}: {
  readonly onHasUpdateChange?: (hasUpdate: boolean) => void;
  readonly initialData?: UpdatesSnapshot;
} = {}) {
  const [data, setData] = useState<UpdatesSnapshot>(
    initialData ?? DEFAULT_UPDATES,
  );
  const [checking, setChecking] = useState(false);
  const [installing, setInstalling] = useState(false);
  const [username, setUsername] = useState(initialData?.githubUsername ?? "");
  const [copiedCla, setCopiedCla] = useState(false);

  const apply = (snap: UpdatesSnapshot | null) => {
    if (!snap) return;
    setData(snap);
    setUsername(snap.githubUsername);
    onHasUpdateChange?.(snap.hasActionableUpdate);
  };

  useEffect(() => {
    if (!initialData) {
      void dashboardInvokeSafe<UpdatesSnapshot>("dashboard_updates_get").then(
        apply,
      );
    }
  }, [initialData]);

  useEffect(() => {
    if (!installing) return;
    const timer = setInterval(() => {
      void dashboardInvokeSafe<UpdatesSnapshot>("dashboard_updates_get").then(
        apply,
      );
    }, 500);
    return () => clearInterval(timer);
  }, [installing]);

  const installNow = () => {
    setInstalling(true);
    void dashboardInvokeSafe<UpdatesSnapshot>("dashboard_updates_install")
      .then(apply)
      .finally(() => setInstalling(false));
  };

  const checkNow = () => {
    setChecking(true);
    void dashboardInvokeSafe<UpdatesSnapshot>("dashboard_updates_check")
      .then(apply)
      .finally(() => setChecking(false));
  };

  return (
    <DashboardScroll>
      <DashboardSection title="Current Build">
        <div className="dash-row">
          <div className="dash-col">
            <div className="dash-row">
              <span className="dash-title">Friday {data.version}</span>
              <span className="dash-pill">
                {data.channel === "local" ? "Local build" : "Release"}
              </span>
              {data.shortCommit && (
                <span className="dash-caption dash-mono">{data.shortCommit}</span>
              )}
            </div>
            <span className="dash-caption">
              {data.lastChecked
                ? `Last checked ${data.lastChecked}.`
                : "Automatic checks run on launch and every 4 hours."}
            </span>
          </div>
          <span className="dash-spacer" />
          <button
            type="button"
            className="dash-btn"
            disabled={checking}
            onClick={checkNow}
          >
            {checking ? "Checking…" : "Check Now"}
          </button>
        </div>

        {data.errorMessage ? (
          <>
            <DashboardDivider />
            <div className="dash-row">
              <StatusDot color="error" />
              <span className="dash-caption dash-error">{data.errorMessage}</span>
            </div>
          </>
        ) : data.statusMessage ? (
          <>
            <DashboardDivider />
            <div className="dash-row">
              <StatusDot color="ok" />
              <span className="dash-caption">{data.statusMessage}</span>
            </div>
          </>
        ) : null}
      </DashboardSection>

      <DashboardSection title="Release Updates">
        {data.available ? (
          <div className="dash-col dash-col--gap-sm">
            <div className="dash-row">
              <StatusDot color="accent" />
              <span className="dash-title">
                Friday {data.available.version} (build {data.available.build}) is
                available
              </span>
            </div>
            {data.available.notes.length > 0 && (
              <div className="dash-tile dash-col">
                <span className="dash-caption" style={{ fontWeight: 600 }}>
                  What’s new
                </span>
                {data.available.notes.slice(0, 6).map((note) => (
                  <span key={note} className="dash-caption">
                    • {note}
                  </span>
                ))}
              </div>
            )}
            <div className="dash-row">
              <button
                type="button"
                className="dash-btn dash-btn--primary"
                disabled={installing}
                onClick={installNow}
              >
                {installing ? "Installing…" : "Install Update"}
              </button>
              <button
                type="button"
                className="dash-btn"
                disabled={installing}
                onClick={() =>
                  void dashboardInvokeSafe<UpdatesSnapshot>(
                    "dashboard_updates_skip",
                  ).then(apply)
                }
              >
                Skip Build
              </button>
            </div>
          </div>
        ) : (
          <div className="dash-row">
            <StatusDot color="ok" />
            <span className="dash-caption">
              {data.lastChecked
                ? "You're running the latest release of Friday."
                : "Click Check Now to check friday.vastveit.dev for new releases."}
            </span>
          </div>
        )}
      </DashboardSection>

      <DashboardSection title="Contributor License Agreement (CLA)">
        <span className="dash-caption">
          Before your first pull request to Friday can be merged, sign the CLA
          once by commenting on your PR. You keep copyright to your work.
        </span>
        <div className="dash-row">
          <input
            type="text"
            className="dash-input"
            style={{ width: 220 }}
            placeholder="GitHub username"
            value={username}
            onChange={(e) => setUsername(e.target.value)}
            onBlur={() =>
              void dashboardInvokeSafe<UpdatesSnapshot>(
                "dashboard_updates_set_github_username",
                { username },
              ).then(apply)
            }
          />
          <button
            type="button"
            className="dash-btn"
            onClick={() => {
              if (typeof navigator !== "undefined" && navigator.clipboard) {
                void navigator.clipboard.writeText(data.claPhrase);
                setCopiedCla(true);
              }
            }}
          >
            {copiedCla ? "Copied CLA Phrase" : "Copy CLA Phrase"}
          </button>
          <button
            type="button"
            className="dash-btn"
            onClick={() => void openExternalUrl(`${data.repoUrl}/blob/main/CLA.md`)}
          >
            Open CLA.md on GitHub
          </button>
        </div>
        <div className="dash-tile dash-caption dash-mono">{data.claPhrase}</div>
      </DashboardSection>
    </DashboardScroll>
  );
}
