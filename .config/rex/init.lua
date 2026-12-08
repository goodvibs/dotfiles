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

local function tilde_path(path)
  local home = os.getenv("HOME") or ""
  if home ~= "" and path:sub(1, #home) == home then
    return "~" .. path:sub(#home + 1)
  end
  return path
end

rex.action{
  name = "project_session_open",
  title = "Open Project Session (Path)",
  description = "Open or switch to a project session for the given directory.",
  args = {
    project = "string",
    agent_model = "string?",
    agent_mode = "string?",
    agent_prompt = "string?",
  },
  run = function(ctx, args)
    return projects.open(ctx, args.project, nil, {
      model = args.agent_model,
      mode = args.agent_mode,
      prompt = args.agent_prompt,
    })
  end,
}

rex.action{
  name = "project_session_picker",
  title = "Open Project Session",
  description = "Choose a project or worktree and open Helix, an agent, and a shell.",
  keywords = "project repo worktree workspace switch open",
  run = function(ctx)
    local entries = projects.list_entries()
    if #entries == 0 then
      error("No git projects found via ~/.local/bin/project-filter", 0)
    end

    local open_sessions = projects.open_sessions()
    local items = {}
    for _, entry in ipairs(entries) do
      table.insert(items, {
        id = entry.path,
        title = entry.name,
        subtitle = tilde_path(entry.path),
        icon = entry.is_worktree and "branch" or "folder",
        detail = open_sessions[entry.name] and "open" or nil,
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

rex.action{
  name = "worktree_session_create",
  title = "Create Worktree Session (Path)",
  description = "Create a sibling git worktree and open a Rex session for it.",
  args = {
    repo = "string",
    branch = "string",
    base = "string?",
    agent_model = "string?",
    agent_mode = "string?",
    agent_prompt = "string?",
  },
  run = function(ctx, args)
    return projects.create_worktree(ctx, args.repo, args.branch, args.base, {
      model = args.agent_model,
      mode = args.agent_mode,
      prompt = args.agent_prompt,
    })
  end,
}

rex.action{
  name = "worktree_session_new",
  title = "New Worktree Session",
  description = "Create a sibling git worktree for a repo and open its Rex session.",
  keywords = "worktree branch new create session",
  run = function(ctx)
    local items = {}
    for _, entry in ipairs(projects.list_entries()) do
      if not entry.is_worktree then
        table.insert(items, {
          id = entry.path,
          title = entry.name,
          subtitle = tilde_path(entry.path),
          icon = "folder",
        })
      end
    end
    if #items == 0 then
      error("No git repositories found via ~/.local/bin/project-filter", 0)
    end

    local repo_dir, why, detail = rex.ui.pick{
      title = "New Worktree: Choose Repository",
      placeholder = "Filter repositories…",
      items = items,
    }
    if repo_dir == nil then
      if why == "cancelled" then return end
      error("Repository picker failed (" .. tostring(why) .. (detail and (": " .. detail) or "") .. ")", 0)
    end

    local repo_name = repo_dir:match("([^/]+)$") or repo_dir
    local branch, input_why, input_detail = rex.ui.input{
      title = "New Worktree Branch (" .. repo_name .. ")",
      placeholder = "feat/my-branch",
    }
    if branch == nil then
      if input_why == "cancelled" then return end
      error("Branch prompt failed (" .. tostring(input_why) .. (input_detail and (": " .. input_detail) or "") .. ")", 0)
    end

    return projects.create_worktree(ctx, repo_dir, branch)
  end,
}

rex.action{
  name = "worktree_session_remove",
  title = "Remove Worktree Session",
  description = "Remove a clean git worktree and close its Rex session (keeps git branch).",
  keywords = "worktree remove delete cleanup close",
  run = function()
    local open_sessions = projects.open_sessions()
    local items = {}
    for _, entry in ipairs(projects.list_entries()) do
      if entry.is_worktree then
        table.insert(items, {
          id = entry.path,
          title = entry.name,
          subtitle = tilde_path(entry.path),
          icon = "branch",
          detail = open_sessions[entry.name] and "open" or nil,
        })
      end
    end
    if #items == 0 then
      error("No linked git worktrees found", 0)
    end

    local chosen, why, detail = rex.ui.pick{
      title = "Remove Worktree",
      placeholder = "Filter worktrees…",
      items = items,
    }
    if chosen == nil then
      if why == "cancelled" then return end
      error("Worktree picker failed (" .. tostring(why) .. (detail and (": " .. detail) or "") .. ")", 0)
    end

    local name = chosen:match("([^/]+)$") or chosen
    local confirm, confirm_why, confirm_detail = rex.ui.pick{
      title = "Remove worktree \"" .. name .. "\"?",
      placeholder = "Confirm removal (keeps git branch)…",
      items = {
        { id = "remove", title = "Remove worktree \"" .. name .. "\"", subtitle = tilde_path(chosen), icon = "branch" },
        { id = "cancel", title = "Cancel" },
      },
    }
    if confirm == nil then
      if confirm_why == "cancelled" then return end
      error("Confirmation failed (" .. tostring(confirm_why) .. (confirm_detail and (": " .. confirm_detail) or "") .. ")", 0)
    end
    if confirm ~= "remove" then
      return
    end

    return projects.remove_worktree(chosen)
  end,
}

rex.bind("ctrl+shift+[KeyP]", "project_session_picker")
rex.bind("ctrl+shift+[KeyW]", "worktree_session_new")

-- Remove the default arrow-key focus shortcuts.
rex.unbind("alt+cmd+left")
rex.unbind("alt+cmd+right")
rex.unbind("alt+cmd+up")
rex.unbind("alt+cmd+down")
