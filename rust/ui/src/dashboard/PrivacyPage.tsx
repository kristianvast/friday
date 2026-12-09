import { useEffect, useState } from "react";
import { PrivacyCaptureSection } from "./PrivacyCaptureSection";
import { dashboardInvokeSafe } from "./bridge";
import {
  DashboardDivider,
  DashboardScroll,
  DashboardSection,
  StatusDot,
  ToggleSwitch,
} from "./components";
import type { PrivacySnapshot } from "./typesSystem";

const DEFAULT_PRIVACY: PrivacySnapshot = {
  platformLabel: "System",
  permissions: [
    {
      id: "microphone",
      title: "Microphone",
      detail:
        "Lets Friday hear you when you hold the talk key, and listen for her wake word.",
      state: "granted",
    },
    {
      id: "screen",
      title: "Screen",
      detail:
        "Lets Friday see the active screen while a voice conversation is open.",
      state: "granted",
    },
    {
      id: "accessibility",
      title: "Accessibility",
      detail:
        "Lets Friday read controls, switch tabs, and act on your desktop when asked.",
      state: "granted",
    },
  ],
  capturePaused: false,
  ignoreList: [],
  launchAtLogin: true,
  showInDock: false,
};

export function PrivacyPage({
  initialData,
}: {
  readonly initialData?: PrivacySnapshot;
} = {}) {
  const [data, setData] = useState<PrivacySnapshot>(
    initialData ?? DEFAULT_PRIVACY,
  );

  const reload = () => {
    void dashboardInvokeSafe<PrivacySnapshot>("dashboard_privacy_get").then(
      (snap) => {
        if (snap) setData(snap);
      },
    );
  };

  useEffect(() => {
    if (!initialData) reload();
  }, [initialData]);

  return (
    <DashboardScroll>
      <DashboardSection
        title="System Permissions"
        header={
          <div className="dash-row" style={{ width: "100%" }}>
            <span>{data.platformLabel} Permissions</span>
            <span className="dash-spacer" />
            <button
              type="button"
              className="dash-btn dash-btn--link"
              onClick={reload}
            >
              Refresh
            </button>
          </div>
        }
      >
        {data.permissions.map((perm, idx) => {
          const granted = perm.state === "granted";
          const statusText =
            perm.state === "granted"
              ? "Working"
              : perm.state === "restart"
                ? "Allowed, restart needed"
                : "Not working";
          return (
            <div key={perm.id} className="dash-col dash-col--gap-sm">
              {idx > 0 && <DashboardDivider />}
              <div className="dash-row">
                <StatusDot color={granted ? "ok" : "warn"} />
                <div className="dash-col" style={{ flex: 1 }}>
                  <div className="dash-row">
                    <span className="dash-title">{perm.title}</span>
                    <span className={`dash-caption ${granted ? "dash-ok" : "dash-warn"}`}>
                      {statusText}
                    </span>
                  </div>
                  <span className="dash-caption">{perm.detail}</span>
                </div>
              </div>
            </div>
          );
        })}
      </DashboardSection>

      <PrivacyCaptureSection
        capturePaused={data.capturePaused}
        ignoreList={data.ignoreList}
        onPause={(minutes) =>
          void dashboardInvokeSafe<PrivacySnapshot>(
            "dashboard_privacy_pause_capture",
            { minutes },
          ).then((snap) => {
            if (snap) setData(snap);
          })
        }
        onSetIgnoreList={(entries) =>
          void dashboardInvokeSafe<PrivacySnapshot>(
            "dashboard_privacy_set_ignore_list",
            { entries },
          ).then((snap) => {
            if (snap) setData(snap);
          })
        }
      />

      <DashboardSection title="Startup">
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Launch at Login</span>
            <span className="dash-caption">
              Starts Friday quietly in the system tray. Only the wake word
              listens, if it is on.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.launchAtLogin}
            ariaLabel="Launch at Login"
            onChange={(v) =>
              void dashboardInvokeSafe<PrivacySnapshot>(
                "dashboard_privacy_set_startup",
                { launchAtLogin: v },
              ).then((snap) => {
                if (snap) setData(snap);
              })
            }
          />
        </div>
        <DashboardDivider />
        <div className="dash-row">
          <div className="dash-col">
            <span className="dash-title">Desktop shortcut</span>
            <span className="dash-caption">
              Keeps a Friday shortcut on the desktop. Opening it while Friday runs opens Friday Chat.
            </span>
          </div>
          <span className="dash-spacer" />
          <ToggleSwitch
            checked={data.showInDock}
            ariaLabel="Desktop shortcut"
            onChange={(v) =>
              void dashboardInvokeSafe<PrivacySnapshot>(
                "dashboard_privacy_set_startup",
                { showInDock: v },
              ).then((snap) => {
                if (snap) setData(snap);
              })
            }
          />
        </div>
      </DashboardSection>
    </DashboardScroll>
  );
}
