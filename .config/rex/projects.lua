-- UI-less project discovery, worktree lifecycle, and Rex session management.
--
-- Project discovery delegates to ~/.local/bin/project-filter and worktree
-- operations delegate to ~/.local/bin/worktree-{new,rm} so shell tools and
-- Rex share a single source of truth.

local M = {}

local function home_dir()
  return os.getenv("HOME") or ""
end

local function exec_env()
  local home = home_dir()
  local base_path = os.getenv("PATH") or "/usr/bin:/bin"
  return {
    HOME = home,
    PATH = home .. "/.local/bin:/opt/homebrew/bin:/usr/local/bin:" .. base_path,
  }
end

local function expand_path(dir)
  local home = home_dir()
  if home ~= "" then
    if dir == "~" then
      return home
    elseif dir:sub(1, 2) == "~/" then
      return home .. dir:sub(2)
    end
  end
  return dir
end

local function trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Return true when `dir` is a linked git worktree (its `.git` is a file, not a directory).
--- @param dir string
--- @return boolean
function M.is_worktree(dir)
  local head = io.open(dir .. "/.git/HEAD", "r")
  if head ~= nil then
    head:close()
    return false
  end
  local dotgit = io.open(dir .. "/.git", "r")
  if dotgit ~= nil then
    dotgit:close()
    return true
  end
  return false
end

--- Discover git project and worktree directories via ~/.local/bin/project-filter,
--- sorted case-insensitively by repository basename.
--- @return string[]
function M.list()
  local home = home_dir()
  local filter = home .. "/.local/bin/project-filter"

  local res, err = rex.exec({ filter }, {
    env = exec_env(),
    stderr = false,
  })
  if err ~= nil then
    error("Could not run " .. filter .. ": " .. err, 0)
  end
  if res == nil or res.stdout == "" then
    return {}
  end

  local projects = {}
  for line in res.stdout:gmatch("[^\r\n]+") do
    local dir = line:gsub("/+$", "")
    if dir ~= "" then
      table.insert(projects, dir)
    end
  end

  table.sort(projects, function(a, b)
    local name_a = (a:match("([^/]+)$") or a):lower()
    local name_b = (b:match("([^/]+)$") or b):lower()
    if name_a ~= name_b then return name_a < name_b end
    return a < b
  end)

  return projects
end

--- Discover projects with metadata (`path`, `name`, `is_worktree`).
--- @return { path: string, name: string, is_worktree: boolean }[]
function M.list_entries()
  local entries = {}
  for _, dir in ipairs(M.list()) do
    table.insert(entries, {
      path = dir,
      name = dir:match("([^/]+)$") or dir,
      is_worktree = M.is_worktree(dir),
    })
  end
  return entries
end

--- Return a lookup table mapping open session labels to session IDs.
--- @return table<string, string>
function M.open_sessions()
  local sessions = {}
  local listed = rex.call("session.list")
  if listed ~= nil and listed.sessions ~= nil then
    for _, s in ipairs(listed.sessions) do
      if s.label ~= nil and s.label ~= "" then
        sessions[s.label] = s.session_id
      end
    end
  end
  return sessions
end

--- Build the argv list for launching the Agent tab with optional model, mode, and prompt.
--- @param agent_opts { model: string?, mode: string?, prompt: string? }?
--- @return string[]
function M.build_agent_command(agent_opts)
  local cmd = { "agent" }
  if type(agent_opts) ~= "table" then
    return cmd
  end

  local model = trim(agent_opts.model)
  if model ~= "" then
    table.insert(cmd, "--model")
    table.insert(cmd, model)
  end

  local mode = trim(agent_opts.mode)
  if mode ~= "" then
    if mode ~= "plan" and mode ~= "ask" then
      error("Invalid agent_mode: " .. mode .. " (expected 'plan' or 'ask')", 0)
    end
    table.insert(cmd, "--mode")
    table.insert(cmd, mode)
  end

  local prompt = trim(agent_opts.prompt)
  if prompt ~= "" then
    table.insert(cmd, prompt)
  end

  return cmd
end

--- Open an existing project session or create a new one with Editor, Agent, and Shell windows.
--- @param ctx rex.Context?
--- @param dir string
--- @param open_sessions table<string, string>?
--- @param agent_opts { model: string?, mode: string?, prompt: string? }?
--- @return { session_id: string, existing: boolean }
function M.open(ctx, dir, open_sessions, agent_opts)
  if type(dir) ~= "string" or dir == "" then
    error("Project directory is required", 0)
  end

  dir = expand_path(dir):gsub("/+$", "")
  local session_name = dir:match("([^/]+)$") or dir

  local sessions = open_sessions or M.open_sessions()
  local existing_id = sessions[session_name]
  if existing_id ~= nil then
    if ctx ~= nil and ctx.client_id ~= nil then
      rex.client.queue("session.select", { session_id = existing_id })
    end
    return { session_id = existing_id, existing = true }
  end

  local agent_cmd = M.build_agent_command(agent_opts)

  local created, err = rex.call("session.create", {
    label = session_name,
    initial_windows = {
      {
        window_label = "Editor",
        layout = rex.layout.block{
          flavor = "com.superlogical.terminal.shell",
          options = { cwd = dir, command = { "hx", "." } },
        },
      },
      {
        window_label = "Agent",
        layout = rex.layout.block{
          flavor = "com.superlogical.terminal.shell",
          options = { cwd = dir, command = agent_cmd },
        },
      },
      {
        window_label = "Shell",
        layout = rex.layout.block{
          flavor = "com.superlogical.terminal.shell",
          options = { cwd = dir },
        },
      },
    },
  })
  if err ~= nil then error(err, 0) end
  if created == nil or created.session_id == nil then
    error("Could not create session for " .. session_name, 0)
  end

  local first_window_id = created.initial_windows
    and created.initial_windows[1]
    and created.initial_windows[1].window_id

  if ctx ~= nil and ctx.client_id ~= nil then
    rex.client.queue("session.select", {
      session_id = created.session_id,
      window_id = first_window_id,
    })
  end

  return { session_id = created.session_id, existing = false }
end

--- Create a sibling git worktree via ~/.local/bin/worktree-new and open its Rex session.
--- @param ctx rex.Context?
--- @param repo_dir string
--- @param branch string
--- @param base_ref string?
--- @param agent_opts { model: string?, mode: string?, prompt: string? }?
--- @return { path: string, session_id: string, existing: boolean }
function M.create_worktree(ctx, repo_dir, branch, base_ref, agent_opts)
  repo_dir = expand_path(trim(repo_dir)):gsub("/+$", "")
  branch = trim(branch)
  if repo_dir == "" then
    error("Repository directory is required", 0)
  end
  if branch == "" then
    error("Branch name is required", 0)
  end

  -- Validate agent options up front so invalid flags fail before creating a worktree.
  M.build_agent_command(agent_opts)

  local script = home_dir() .. "/.local/bin/worktree-new"
  local argv = { script, branch, "--repo", repo_dir }
  if base_ref ~= nil and trim(base_ref) ~= "" then
    table.insert(argv, "--base")
    table.insert(argv, trim(base_ref))
  end

  local res, err = rex.exec(argv, {
    env = exec_env(),
  })
  if err ~= nil then
    error("Could not run " .. script .. ": " .. err, 0)
  end
  if res == nil or not res.ok then
    local msg = trim(res and res.stderr or "")
    if msg == "" then
      msg = "worktree-new exited with code " .. tostring(res and res.code)
    end
    error(msg, 0)
  end

  local created_path = trim(res.stdout)
  if created_path == "" then
    error("worktree-new did not output a worktree path", 0)
  end

  local opened = M.open(ctx, created_path, nil, agent_opts)
  return {
    path = created_path,
    session_id = opened.session_id,
    existing = opened.existing,
  }
end

--- Remove a clean linked git worktree via ~/.local/bin/worktree-rm and close its Rex session if open.
--- Removes the worktree first so uncommitted changes abort safely without closing the session.
--- @param worktree_dir string
--- @return { path: string, session_destroyed: boolean }
function M.remove_worktree(worktree_dir)
  worktree_dir = expand_path(trim(worktree_dir)):gsub("/+$", "")
  if worktree_dir == "" then
    error("Worktree directory is required", 0)
  end
  if not M.is_worktree(worktree_dir) then
    error("Not a linked git worktree: " .. worktree_dir, 0)
  end

  local script = home_dir() .. "/.local/bin/worktree-rm"
  local res, err = rex.exec({ script, worktree_dir }, {
    env = exec_env(),
  })
  if err ~= nil then
    error("Could not run " .. script .. ": " .. err, 0)
  end
  if res == nil or not res.ok then
    local msg = trim(res and res.stderr or "")
    if msg == "" then
      msg = "worktree-rm exited with code " .. tostring(res and res.code)
    end
    error(msg, 0)
  end

  local session_name = worktree_dir:match("([^/]+)$") or worktree_dir
  local existing_id = M.open_sessions()[session_name]
  local destroyed = false
  if existing_id ~= nil then
    local _, destroy_err = rex.call("session.destroy", { session_id = existing_id })
    if destroy_err ~= nil then
      -- Rex requires the connection to be attached before session.destroy.
      rex.call("session.attach", { session_id = existing_id })
      local _, retry_err = rex.call("session.destroy", { session_id = existing_id })
      if retry_err == nil then
        destroyed = true
      end
    else
      destroyed = true
    end
  end

  return {
    path = worktree_dir,
    session_destroyed = destroyed,
  }
end

return M
