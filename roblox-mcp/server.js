#!/usr/bin/env node
// Roblox Forge MCP: lets Claude Code build GUIs and scripts inside Roblox Studio.
//
// Claude Code <--stdio/MCP--> this server <--HTTP localhost--> Studio plugin
// The plugin long-polls GET /poll for commands and POSTs results to /result.

import http from "node:http";
import { randomUUID } from "node:crypto";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";

const PORT = Number(process.env.ROBLOX_MCP_PORT || 44755);
const COMMAND_TIMEOUT_MS = 30000;
const POLL_HOLD_MS = 20000;

// ---------- bridge to Studio ----------
const queue = [];            // commands waiting for the plugin
const pending = new Map();   // id -> { resolve, reject, timer }
let waitingPoll = null;      // a held /poll response
let lastSeen = 0;

function sendToStudio(action, args) {
  return new Promise((resolve, reject) => {
    const id = randomUUID();
    const timer = setTimeout(() => {
      pending.delete(id);
      const i = queue.findIndex((c) => c.id === id);
      if (i >= 0) queue.splice(i, 1);
      reject(new Error(
        Date.now() - lastSeen > 30000
          ? "Roblox Studio is not connected. Open Studio, install the RobloxForgeMCP plugin, and click 'Connect'."
          : "Studio did not answer in time."
      ));
    }, COMMAND_TIMEOUT_MS);
    pending.set(id, { resolve, reject, timer });
    queue.push({ id, action, args });
    flush();
  });
}

function flush() {
  if (waitingPoll && queue.length) {
    const res = waitingPoll;
    waitingPoll = null;
    clearTimeout(res._holdTimer);
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ commands: queue.splice(0) }));
  }
}

const httpServer = http.createServer((req, res) => {
  lastSeen = Date.now();
  if (req.method === "GET" && req.url.startsWith("/poll")) {
    if (waitingPoll) { // replace stale poll
      clearTimeout(waitingPoll._holdTimer);
      waitingPoll.writeHead(200, { "Content-Type": "application/json" });
      waitingPoll.end(JSON.stringify({ commands: [] }));
    }
    waitingPoll = res;
    res._holdTimer = setTimeout(() => {
      if (waitingPoll === res) {
        waitingPoll = null;
        res.writeHead(200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ commands: [] }));
      }
    }, POLL_HOLD_MS);
    flush();
    return;
  }
  if (req.method === "POST" && req.url.startsWith("/result")) {
    let body = "";
    req.on("data", (c) => (body += c));
    req.on("end", () => {
      try {
        const { id, ok, result, error } = JSON.parse(body);
        const p = pending.get(id);
        if (p) {
          clearTimeout(p.timer);
          pending.delete(id);
          ok ? p.resolve(result) : p.reject(new Error(error || "Studio error"));
        }
        res.writeHead(200).end("ok");
      } catch (e) {
        res.writeHead(400).end(String(e));
      }
    });
    return;
  }
  res.writeHead(404).end();
});

httpServer.on("error", (e) => {
  console.error(`[roblox-forge-mcp] HTTP bridge error on port ${PORT}: ${e.message}`);
});
httpServer.listen(PORT, "127.0.0.1", () =>
  console.error(`[roblox-forge-mcp] Studio bridge listening on http://127.0.0.1:${PORT}`)
);

// ---------- MCP tools ----------
const mcp = new McpServer({ name: "roblox-forge", version: "1.0.0" });

const text = (v) => ({
  content: [{ type: "text", text: typeof v === "string" ? v : JSON.stringify(v, null, 2) }],
});
const call = (action) => async (args) => {
  try {
    return text(await sendToStudio(action, args));
  } catch (e) {
    return { ...text(e.message), isError: true };
  }
};

const PATH_HELP =
  'Instance path from game, dot-separated, e.g. "StarterGui.MainMenu.PlayButton" or "Workspace.Map".';

const VALUE_HELP = `Property values: numbers, booleans and strings pass as-is.
Typed values use {"type": ..., "value": [...]}:
  UDim2 [xScale, xOffset, yScale, yOffset] | UDim [scale, offset] | Vector2 [x,y] | Vector3 [x,y,z]
  Color3 [r,g,b] (0-255) | CFrame [x,y,z] | NumberRange [min,max] | ColorSequence [[r,g,b],[r,g,b]]
  NumberSequence [a,b] | Enum "Enum.Font.GothamBold" (or plain string "Enum.X.Y") | Instance "path.to.instance"`;

const nodeSchema = z.lazy(() =>
  z.object({
    className: z.string().describe("Roblox class, e.g. Frame, TextButton, UICorner, UIStroke, UIGradient, LocalScript"),
    name: z.string().optional(),
    properties: z.record(z.any()).optional().describe(VALUE_HELP),
    source: z.string().optional().describe("Source code, for Script/LocalScript/ModuleScript"),
    children: z.array(nodeSchema).optional(),
  })
);

mcp.tool(
  "studio_status",
  "Check whether Roblox Studio is connected, and return the place name and selection.",
  {},
  call("status")
);

mcp.tool(
  "get_tree",
  "List the instance tree under a path. Use this to see what exists before editing.",
  {
    path: z.string().default("game").describe(PATH_HELP + ' Use "game" for top level.'),
    depth: z.number().int().min(0).max(8).default(2),
  },
  call("get_tree")
);

mcp.tool(
  "get_properties",
  "Read common properties of an instance (and the source if it is a script).",
  { path: z.string().describe(PATH_HELP) },
  call("get_properties")
);

mcp.tool(
  "build_instances",
  `Create a tree of instances under a parent in one call. Best tool for GUIs:
e.g. parent "StarterGui", node {className:"ScreenGui", name:"Shop", children:[{className:"Frame", properties:{Size:{type:"UDim2",value:[0.4,0,0.5,0]}}, children:[{className:"UICorner"}]}]}.
Undo-able in Studio (Ctrl+Z). ${VALUE_HELP}`,
  {
    parent: z.string().describe(PATH_HELP),
    node: nodeSchema,
    replaceExisting: z.boolean().default(false).describe("Delete an existing child with the same name first"),
  },
  call("build")
);

mcp.tool(
  "set_properties",
  "Set one or more properties on an existing instance. " + VALUE_HELP,
  { path: z.string().describe(PATH_HELP), properties: z.record(z.any()) },
  call("set_properties")
);

mcp.tool(
  "write_script",
  "Create or overwrite a Script, LocalScript or ModuleScript with Luau source.",
  {
    parent: z.string().describe(PATH_HELP),
    name: z.string(),
    className: z.enum(["Script", "LocalScript", "ModuleScript"]).default("Script"),
    source: z.string(),
  },
  call("write_script")
);

mcp.tool(
  "delete_instance",
  "Delete an instance (undo-able with Ctrl+Z in Studio).",
  { path: z.string().describe(PATH_HELP) },
  call("delete")
);

mcp.tool(
  "run_luau",
  "Run Luau code in Studio's edit context (plugin security). Use `return` to send a value back; print() output is captured too.",
  { code: z.string() },
  call("run_luau")
);

await mcp.connect(new StdioServerTransport());
