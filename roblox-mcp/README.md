# Roblox Forge MCP

A free alternative to ForgeGUI. It runs as an MCP server for Claude Code. Claude writes the GUIs and Luau scripts, and this server puts them straight into your open Roblox Studio place.

```
Claude Code <-- MCP (stdio) --> server.js <-- HTTP 127.0.0.1:44755 --> Studio plugin
```

## Setup

1. Install Node.js 18 or newer.
2. Install the server:
   ```
   cd roblox-mcp
   npm install
   ```
3. Add it to Claude Code (use the full path to `server.js`):
   ```
   claude mcp add roblox-forge -- node /full/path/to/roblox-mcp/server.js
   ```
4. Install the Studio plugin. Copy `plugin/RobloxForgeMCP.server.lua` into your Studio plugins folder:
   - Windows: `%LOCALAPPDATA%\Roblox\Plugins\`
   - macOS: `~/Documents/Roblox/Plugins/`

   Or open the file in Studio, paste it into a Script, right-click it and choose **Save as Local Plugin**.
5. Restart Studio, open a place, and click **Roblox Forge MCP > Connect** in the Plugins tab. Allow HTTP access to `127.0.0.1` when Studio asks.
6. Start Claude Code and ask, for example: "Make a shop GUI in StarterGui with 3 item cards and a close button."

## Tools

| Tool | What it does |
| --- | --- |
| `studio_status` | Checks the connection and returns the place name and selection |
| `get_tree` | Lists instances under a path |
| `get_properties` | Reads properties and script source |
| `build_instances` | Creates a whole instance tree (ScreenGui, Frames, UICorner, scripts) in one call |
| `set_properties` | Changes properties on an existing instance |
| `write_script` | Creates or overwrites a Script, LocalScript or ModuleScript |
| `delete_instance` | Deletes an instance |
| `run_luau` | Runs Luau in Studio and returns its output |

Every change is recorded in Studio's undo history, so Ctrl+Z reverts it.

## Notes

- Claude Code must be running for the plugin to connect, because Claude Code starts the server.
- Change the port with the `ROBLOX_MCP_PORT` environment variable. Also change `PORT` at the top of the plugin.
- `run_luau` runs code with plugin permissions in your place. Read what Claude runs if you are unsure.
