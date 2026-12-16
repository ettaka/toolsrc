-- Sync the PKB git repo in one step: save the PKB buffers, commit everything as "update", pull --rebase, push.
-- The remote is whatever the repo's branch tracks (on the laptop e.g. phone:git/pkb.git, see ssh/phone.conf).
-- Runs asynchronously; after the pull, open buffers of changed notes are reloaded and pkb rescans them.
local M = {}

M.message = "update"

local running = false

local function notify(msg, level)
  vim.notify("PKB sync: " .. msg, level or vim.log.levels.INFO)
end

local function under(root, path)
  return path ~= "" and vim.startswith(vim.fs.normalize(path), vim.fs.normalize(root) .. "/")
end

-- Write the modified buffers inside root. Returns nil, error on failure.
local function save_buffers(root)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].modified and vim.bo[buf].buftype == "" and under(root, name) then
      local ok, err = pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("silent write") end)
      if not ok then return nil, name .. ": " .. tostring(err) end
    end
  end
  return true
end

-- Reload every unmodified note buffer under root: a rebase rewrites files even when their content ends up the same,
-- and a stale buffer would make the next :write ask "file has changed since reading it".
local function reload_buffers(root)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and not vim.bo[buf].modified
        and under(root, vim.api.nvim_buf_get_name(buf)) then
      pcall(vim.api.nvim_buf_call, buf, function() vim.cmd("silent edit") end)
    end
  end
end

-- pkb rescans the notes the pull changed (paths relative to root).
local function rescan(root, rel_paths)
  local abs = {}
  for _, rel in ipairs(rel_paths) do table.insert(abs, root .. "/" .. rel) end
  local ok, notifier = pcall(require, "pkb.notifier")
  if ok and #abs > 0 then pcall(notifier.rescan_files, abs) end
end

-- opts.root (default $PKB_ROOT or ~/pkb), opts.on_done(ok, msg) for tests and callers.
function M.sync(opts)
  opts = opts or {}
  local root = vim.fs.normalize(opts.root or vim.env.PKB_ROOT or "~/pkb")
  local function done(ok, msg)
    running = false
    reload_buffers(root)
    notify(msg, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
    if opts.on_done then opts.on_done(ok, msg) end
  end
  if running then
    notify("already running", vim.log.levels.WARN)
    return
  end
  running = true

  local saved, err = save_buffers(root)
  if not saved then return done(false, "could not save " .. err) end

  local function git(args, cb)
    vim.system(vim.list_extend({ "git", "-C", root }, args), { text = true }, vim.schedule_wrap(cb))
  end
  local function fail(step, r)
    done(false, step .. " failed: " .. vim.trim((r.stderr or "") .. "\n" .. (r.stdout or "")))
  end

  local committed, head_before = false, nil
  local steps
  steps = {
    function() git({ "add", "-A" }, function(r) if r.code ~= 0 then return fail("git add", r) end steps[2]() end) end,
    function()
      git({ "diff", "--cached", "--quiet" }, function(r)
        if r.code == 0 then return steps[3]() end
        git({ "commit", "-q", "-m", M.message }, function(c)
          if c.code ~= 0 then return fail("git commit", c) end
          committed = true
          steps[3]()
        end)
      end)
    end,
    function()
      git({ "rev-parse", "HEAD" }, function(r)
        head_before = vim.trim(r.stdout or "")
        notify("pulling…")
        git({ "pull", "--rebase", "-q" }, function(p)
          if p.code ~= 0 then
            -- Leave the repo as it was (the local commit stays); the conflict is for a human to resolve.
            git({ "rebase", "--abort" }, function() fail("git pull --rebase", p) end)
            return
          end
          steps[4]()
        end)
      end)
    end,
    function()
      git({ "diff", "--name-only", head_before, "HEAD" }, function(d)
        local changed = vim.split(vim.trim(d.stdout or ""), "\n", { trimempty = true })
        rescan(root, changed)
        git({ "push", "-q" }, function(p)
          if p.code ~= 0 then return fail("git push", p) end
          done(true, ("done (%s, %d file%s pulled)"):format(committed and "committed" or "nothing to commit",
            #changed, #changed == 1 and "" or "s"))
        end)
      end)
    end,
  }
  steps[1]()
end

return M
