-- Rex configuration.
--
-- Rex reads this file from ~/.config/rex/init.lua.
-- Validate changes with:
--   rex config check
-- Reload a valid configuration with:
--   rex config reload
--
-- Add bindings, modes, actions, or host declarations here as needed.
-- See https://www.superlogical.com/rex/docs/customize/config.md

-- Custom shortcuts migrated from Rex.app's settings layer.
rex.bind("shift+cmd+r", "session.rename")
rex.bind("shift+cmd+h", "pane.focus.left")
rex.bind("shift+cmd+l", "pane.focus.right")
rex.bind("shift+cmd+k", "pane.focus.up")
rex.bind("shift+cmd+j", "pane.focus.down")

-- Select a window by position within the action's current session.
-- Rex's built-in client.tab.goto indexes across all visible sidebar tabs rather
-- than scoping to the active session.
rex.action{
  name = "session_tab_goto",
  title = "Go to Session Tab",
  description = "Select a numbered tab within the current session.",
  args = { index = "integer" },
  run = function(ctx, args)
    local view, err = rex.session.view{}
    if err ~= nil then error(err, 0) end
    if view == nil or view.windows == nil or #view.windows == 0 then
      return
    end

    local count = #view.windows
    local index = args.index
    if index < 0 then
      index = math.max(1, count + 1 + index)
    elseif index < 1 then
      index = 1
    elseif index > count then
      index = count
    end

    local window = view.windows[index]

    local _, focus_err = rex.session.focus_window{
      window_id = window.window_id,
    }
    if focus_err ~= nil then error(focus_err, 0) end

    if ctx ~= nil and ctx.client_id ~= nil then
      rex.client.queue("session.select", {
        session_id = ctx.session_id,
        window_id = window.window_id,
      })
    end

    return { window_id = window.window_id }
  end,
}

-- Jump to a numbered tab in the currently selected session.
for index = 1, 9 do
  rex.bind("cmd+[Digit" .. index .. "]", "session_tab_goto", { index = index })
end

local projects = require("projects")

rex.action{
  name = "project_session_open",
  title = "Open Project Session (Path)",
  description = "Open or switch to a project session for the given directory.",
  args = { project = "string" },
  run = function(ctx, args)
    return projects.open(ctx, args.project)
  end,
}

rex.action{
  name = "project_session_picker",
  title = "Open Project Session",
  description = "Choose a project and open Helix, an agent, and a shell.",
  keywords = "project repo workspace switch open",
  run = function(ctx)
    local home = os.getenv("HOME") or ""
    local dirs = projects.list()
    if #dirs == 0 then
      error("No git projects found via ~/.local/bin/project-filter", 0)
    end

    local open_sessions = projects.open_sessions()
    local items = {}
    for _, path in ipairs(dirs) do
      local name = path:match("([^/]+)$") or path
      local subtitle = path
      if home ~= "" and path:sub(1, #home) == home then
        subtitle = "~" .. path:sub(#home + 1)
      end
      table.insert(items, {
        id = path,
        title = name,
        subtitle = subtitle,
        icon = "folder",
        detail = open_sessions[name] and "open" or nil,
      })
    end

    local chosen, why, detail = rex.ui.pick{
      title = "Open Project Session",
      placeholder = "Filter projects…",
      items = items,
    }
    if chosen == nil then
      if why == "cancelled" then return end
      error("Project picker failed (" .. tostring(why) .. (detail and (": " .. detail) or "") .. ")", 0)
    end

    return projects.open(ctx, chosen, open_sessions)
  end,
}

rex.bind("ctrl+shift+[KeyP]", "project_session_picker")

-- Remove the default arrow-key focus shortcuts.
rex.unbind("alt+cmd+left")
rex.unbind("alt+cmd+right")
rex.unbind("alt+cmd+up")
rex.unbind("alt+cmd+down")
