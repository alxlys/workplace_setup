// Installed by workplace_setup (modules/20-task-workspace.sh) to ~/.pi/agent/extensions/workenv-sessions.ts.
// Records every Pi session in the current work item's sessions.md/manifest.md by calling the shared
// shell helper (wi-record-session) so folder resolution lives in one place. Never throws.
import { basename } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI) {
  pi.on("session_start", async (_event, ctx) => {
    try {
      const file = ctx.sessionManager.getSessionFile();
      if (!file) return; // ephemeral session: no transcript to point at
      const id = ctx.sessionManager.getSessionId?.() ?? basename(file, ".jsonl").split("_").pop() ?? "";
      if (!id) return;
      await pi.exec("wi-record-session", ["--agent", "pi", "--session-id", id, "--transcript", file, "--cwd", ctx.cwd], {
        timeout: 5000,
      });
    } catch {
      // best effort
    }
  });
}
