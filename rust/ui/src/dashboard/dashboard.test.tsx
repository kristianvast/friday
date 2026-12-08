import { describe, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { DashboardApp } from "./DashboardApp";
import { StorePage } from "./StorePage";
import {
  describeListingPermissions,
  resolveStoreAction,
} from "./storeLogic";
import {
  DASHBOARD_PAGES,
  DASHBOARD_PAGE_IDS,
  parseDashboardPageId,
  type DashboardPageId,
} from "./types";
import type { InstalledPlugin, PluginListing } from "./typesSystem";

const EXPECTED_SECTIONS: Readonly<Record<DashboardPageId, readonly string[]>> = {
  home: ["Status", "iPhone &amp; Cloud"],
  voice: [
    "Voice",
    "Speech Recognition",
    "Wake Word",
    "Meeting Notes",
    "Talk Shortcuts",
    "Writer Prompts",
  ],
  appearance: ["Face", "Glass"],
  memory: ["Core Memory (core.md)", "Markdown Notes &amp; People"],
  timeline: ["Daily Summaries", "Recent Activity"],
  reminders: ["Upcoming Reminders", "Briefs &amp; Nudges", "Last Delivered Messages"],
  connections: ["MCP Servers", "Skills", "Friday in other apps"],
  store: ["Built in", "Installed", "Community"],
  agents: ["Coding Agents"],
  privacy: ["System Permissions", "Memory capture", "Startup"],
  account: ["Model Provider", "iPhone App (TestFlight)"],
  updates: [
    "Current Build",
    "Release Updates",
    "Contributor License Agreement (CLA)",
  ],
  help: ["Basics", "Actions"],
};

describe("DashboardApp off-screen rendering", () => {
  test("mounts all 13 Mac pages with non-empty metadata and required sections", () => {
    expect(DASHBOARD_PAGE_IDS.length).toBe(13);

    for (const id of DASHBOARD_PAGE_IDS) {
      const meta = DASHBOARD_PAGES[id];
      expect(meta.title.length).toBeGreaterThan(0);
      expect(meta.subtitle.length).toBeGreaterThan(0);

      const html = renderToStaticMarkup(
        <DashboardApp initialPage={id} initialAppearance="dark" />,
      );
      expect(html.includes(`data-dashboard-page="${id}"`)).toBe(true);
      for (const section of EXPECTED_SECTIONS[id]) {
        expect(html.includes(section)).toBe(true);
      }
    }
  });

  test("hides Agent Sessions in sidebar when built-in addon is removed", () => {
    const withAddon = renderToStaticMarkup(
      <DashboardApp initialPage="store" initialAgentsAdded={true} />,
    );
    const withoutAddon = renderToStaticMarkup(
      <DashboardApp initialPage="store" initialAgentsAdded={false} />,
    );
    expect(withAddon.includes('data-nav="agents"')).toBe(true);
    expect(withoutAddon.includes('data-nav="agents"')).toBe(false);
  });

  test("parseDashboardPageId resolves known ids case-insensitively and falls back to home", () => {
    expect(parseDashboardPageId("STORE")).toBe("store");
    expect(parseDashboardPageId("updates")).toBe("updates");
    expect(parseDashboardPageId("nonexistent")).toBe("home");
    expect(parseDashboardPageId(null)).toBe("home");
  });
});

describe("Extensions store action resolution", () => {
  const agentsListing: PluginListing = {
    id: "friday-agents",
    name: "Friday Chat",
    author: "Friday",
    summary: "Coding agents desktop app",
    version: "1.2.0",
    url: "https://example.com/agents.zip",
    sha256: "a".repeat(64),
    tools: ["friday_agents_open"],
    app: "Friday Chat.app",
    plugin: "https://example.com/plugin.dylib",
  };

  const pluginListing: PluginListing = {
    id: "computer-use",
    name: "Computer Use",
    author: "Friday",
    summary: "Controls mouse and keyboard",
    version: "2.0.0",
    url: "https://example.com/cu.so",
    sha256: "b".repeat(64),
    tools: ["computer_use_drive"],
    uses: ["screen", "input"],
    tick: true,
  };

  test("shows Install, Update, and Open for Friday Chat app listing", () => {
    expect(resolveStoreAction(agentsListing, [], {})).toEqual({
      label: "Install",
      disabled: false,
    });

    expect(
      resolveStoreAction(agentsListing, [], { "friday-agents": "1.1.0" }),
    ).toEqual({
      label: "Update",
      disabled: false,
    });

    expect(
      resolveStoreAction(agentsListing, [], {
        "friday-agents": "1.2.0",
      }),
    ).toEqual({
      label: "Open",
      disabled: false,
    });

    const html = renderToStaticMarkup(
      <StorePage
        initialData={{
          addons: [
            {
              id: "agents",
              name: "Agent Sessions",
              summary: "Open coding agents",
              added: true,
            },
          ],
          installed: [],
          store: [agentsListing, pluginListing],
          problems: {},
          storeProblem: null,
          appVersions: { "friday-agents": "1.2.0" },
        }}
      />,
    );
    expect(html.includes('data-builtin="friday-chat"')).toBe(true);
    expect(html.includes("Computer Use")).toBe(true);
    expect(html.includes("by Friday")).toBe(true);
    expect(html.split("by Friday").length).toBe(2);

    expect(
      resolveStoreAction(
        agentsListing,
        [],
        { "friday-agents": "1.2.0" },
        "windows-x86_64",
      ),
    ).toEqual({
      label: "Open",
      disabled: false,
    });

    expect(
      resolveStoreAction(
        agentsListing,
        [],
        { "friday-agents": "1.2.0" },
        "linux-x86_64",
      ),
    ).toEqual({
      label: "Open",
      disabled: false,
    });
  });

  test("shows Install, Installed (disabled), and Update for plugin listings", () => {
    expect(resolveStoreAction(pluginListing, [], {})).toEqual({
      label: "Install",
      disabled: false,
    });

    const installedSame: InstalledPlugin = {
      listing: pluginListing,
      enabled: true,
    };
    expect(resolveStoreAction(pluginListing, [installedSame], {})).toEqual({
      label: "Installed",
      disabled: true,
    });

    const installedOld: InstalledPlugin = {
      listing: { ...pluginListing, version: "1.9.0" },
      enabled: true,
    };
    expect(resolveStoreAction(pluginListing, [installedOld], {})).toEqual({
      label: "Update",
      disabled: false,
    });
  });

  test("describeListingPermissions summarizes tools, background tick, and host capabilities", () => {
    const desc = describeListingPermissions(pluginListing);
    expect(desc.includes("Tools: computer_use_drive")).toBe(true);
    expect(desc.includes("Runs in the background and can show notes.")).toBe(true);
    expect(desc.includes("see your screen, use your mouse and keyboard")).toBe(
      true,
    );
  });
});
