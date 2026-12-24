-- Review a PR from its checked-out branch. It uses gh to find the PR's base branch.
--
-- Gutter signs compare with the commit where the PR started, not with the index.
-- open() shows the PR in lazygit as staged changes, and refuses every git write.
local M = { enabled = true }

local bases = {} ---@type table<string, string> worktree root -> name of the PR's base branch
local views = {} ---@type table<string, {key: string, term: snacks.win}> worktree root -> open lazygit
local waiting = {} ---@type table<string, fun(base: string)[]>

local function git(root, ...)
  local r = vim.system({ "git", "-C", root, ... }, { text = true }):wait()
  return r.code == 0 and vim.trim(r.stdout) or nil
end

local function root_of(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  local dir = vim.bo[buf].buftype == "" and name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  return vim.fn.isdirectory(dir) == 1 and git(dir, "rev-parse", "--show-toplevel") or nil
end

-- A detached worktree has no branch to look up, so its PR is found by commit.
local find_base = [[
branch=$(git branch --show-current)
if [ -n "$branch" ]; then
  gh pr view --json headRefName,baseRefName --jq "select(.headRefName == \"$branch\").baseRefName"
else
  sha=$(git rev-parse HEAD)
  gh api "repos/{owner}/{repo}/commits/$sha/pulls" --jq "[.[] | select(.head.sha == \"$sha\")][0].base.ref // empty"
fi]]

local function with_base(root, cb)
  if bases[root] then
    return cb(bases[root])
  end
  if waiting[root] then
    return table.insert(waiting[root], cb)
  end
  waiting[root] = { cb }
  vim.system({ "sh", "-c", find_base }, { cwd = root, text = true, timeout = 10000 }, function(r)
    vim.schedule(function()
      local base = r.code == 0 and vim.trim(r.stdout) or ""
      if base == "" or not git(root, "rev-parse", "--verify", "--quiet", "origin/" .. base) then
        base = (git(root, "symbolic-ref", "--short", "refs/remotes/origin/HEAD") or "origin/master"):gsub(
          "^origin/",
          ""
        )
      end
      bases[root] = base
      local cbs = waiting[root]
      waiting[root] = nil
      for _, f in ipairs(cbs) do
        f(base)
      end
    end)
  end)
end

local function merge_base(root, base)
  return git(root, "merge-base", "origin/" .. base, "HEAD")
end

local function apply(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local root = root_of(buf)
  if not root then
    return
  end
  with_base(root, function(base)
    local rev = M.enabled and merge_base(root, base) or nil
    if not vim.api.nvim_buf_is_valid(buf) or vim.b[buf].pr_review_rev == rev then
      return
    end
    vim.b[buf].pr_review_rev = rev
    vim.api.nvim_buf_call(buf, function()
      require("gitsigns").change_base(rev)
    end)
  end)
end

local function apply_all()
  local gitsigns = package.loaded["gitsigns.cache"]
  for buf in pairs(gitsigns and gitsigns.cache or {}) do
    apply(buf)
  end
end

function M.toggle()
  M.enabled = not M.enabled
  apply_all()
  vim.notify(M.enabled and "Gutter: changes in the whole PR" or "Gutter: uncommitted changes only")
end

function M.on_attach(buf)
  -- In PR mode these keys would put back the code from before the PR.
  for _, key in ipairs({ "ghs", "ghS", "ghr", "ghR" }) do
    for _, mode in ipairs({ "n", "x" }) do
      local lhs = "<leader>" .. key
      local map = vim.api.nvim_buf_call(buf, function()
        return vim.fn.maparg(lhs, mode, false, true)
      end)
      if map.buffer == 1 then
        vim.keymap.set(mode, lhs, function()
          if vim.b[buf].pr_review_rev then
            return vim.notify("The gutter shows the whole PR. Press <leader>gm first.", vim.log.levels.WARN)
          end
          if map.callback then
            return map.callback()
          end
          vim.api.nvim_feedkeys(vim.keycode(map.rhs), "n", false)
        end, { buffer = buf, desc = map.desc, silent = true })
      end
    end
  end
  -- gitsigns registers the buffer after on_attach returns.
  vim.schedule(function()
    apply(buf)
  end)
end

-- The view gets this git. Some lazygit keys (e on a commit, d on a file) rewrite real files,
-- so only the commands that lazygit uses to display are let through.
local readonly_git = [[#!/bin/bash
args=("$@")
while [ $# -gt 0 ]; do
  case $1 in
    -C | -c) shift 2 ;;
    -*) shift ;;
    *) break ;;
  esac
done
case "$1 $2 $3" in
  "  " | "status "* | "diff "* | "show "* | "log "* | "rev-parse "* | "rev-list "* | "for-each-ref "* | "merge-base "* | \
    "cat-file "* | "ls-files "* | "ls-tree "* | "blame "* | "diff-tree "* | "show-ref "* | "version "* | \
    "stash list "* | "stash show "* | "worktree list "* | "tag --list "* | "reflog show "* | "symbolic-ref --short "* | \
    "branch --show-current "* | "branch --points-at="* | "branch --contains "* | \
    "config --get"* | "config --list"* | "config --local --get"*) ;;
  *)
    echo "This view is read-only. Use <leader>gg to change anything." >&2
    exit 1
    ;;
esac
exec @GIT@ "${args[@]}"
]]

local lazygit_config = [[
git:
  autoFetch: false
keybinding:
  universal:
    remove: <disabled>
  files:
    viewResetOptions: <disabled>
]]

local function write(path, text)
  vim.fn.writefile(vim.split(text, "\n"), path)
end

-- lazygit calls this through scripts/lazygit-edit.
function M.edit(file, line)
  vim.schedule(function()
    local buf = vim.api.nvim_get_current_buf()
    for _, term in ipairs(Snacks.terminal.list()) do
      if term.buf == buf then
        term:hide()
      end
    end
    vim.cmd.stopinsert()
    vim.cmd("tab drop " .. vim.fn.fnameescape(file))
    if line > 0 then
      pcall(vim.api.nvim_win_set_cursor, 0, { line, 0 })
    end
  end)
  return ""
end

function M.open()
  local root = root_of(vim.api.nvim_get_current_buf()) or root_of(0)
  if not root then
    return vim.notify("Not in a git worktree", vim.log.levels.WARN)
  end
  with_base(root, function(base)
    local rev = merge_base(root, base)
    if not rev then
      return vim.notify("No common commit with origin/" .. base, vim.log.levels.ERROR)
    end
    local head = git(root, "rev-parse", "HEAD")
    local key = rev .. head
    local view = views[root]
    if view and view.term:buf_valid() then
      if view.key == key then
        return view.term:show():focus()
      end
      view.term:close()
    end
    -- A second git directory for the same files: its HEAD is where the PR started, and its
    -- index is the PR's last commit. The worktree's own HEAD and index do not change.
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. "/bin", "p")
    write(dir .. "/HEAD", rev)
    write(dir .. "/commondir", git(root, "rev-parse", "--path-format=absolute", "--git-common-dir"))
    vim.uv.fs_copyfile(git(root, "rev-parse", "--path-format=absolute", "--git-path", "index"), dir .. "/index")
    local r = vim
      .system({ "git", "read-tree", "--reset", head }, { cwd = root, env = { GIT_DIR = dir, GIT_WORK_TREE = root } })
      :wait()
    if r.code ~= 0 then
      return vim.notify("Cannot prepare the PR view: " .. r.stderr, vim.log.levels.ERROR)
    end
    write(dir .. "/bin/git", (readonly_git:gsub("@GIT@", function()
      return vim.fn.shellescape(vim.fn.exepath("git"))
    end)))
    vim.fn.setfperm(dir .. "/bin/git", "rwxr-xr-x")
    write(dir .. "/lazygit.yml", lazygit_config)

    -- snacks adds its theme to LG_CONFIG_FILE when it first opens lazygit, which can be after this.
    local theme = vim.fs.normalize(vim.fn.stdpath("cache") .. "/lazygit-theme.yml")
    local configs = vim.tbl_filter(function(file)
      return file ~= "" and file ~= theme
    end, vim.split(vim.env.LG_CONFIG_FILE or "", ","))
    vim.list_extend(configs, { theme, dir .. "/lazygit.yml" })
    local term = Snacks.lazygit({
      cwd = root,
      env = {
        GIT_DIR = dir,
        GIT_WORK_TREE = root,
        PATH = dir .. "/bin:" .. vim.env.PATH,
        LG_CONFIG_FILE = table.concat(configs, ","),
      },
    })
    views[root] = { key = key, term = term }
  end)
end

-- Lazygit reads only the files in LG_CONFIG_FILE when it is set, so this includes the user's own file.
local function set_lazygit_config()
  if vim.env.LG_CONFIG_FILE then
    return
  end
  local dir = vim.env.CONFIG_DIR
  if not dir then
    local default = vim.fn.has("mac") == 1 and "~/Library/Application Support" or "~/.config"
    dir = (vim.env.XDG_CONFIG_HOME or vim.fn.expand(default)) .. "/lazygit"
  end
  local files = {}
  if vim.uv.fs_stat(dir .. "/config.yml") then
    table.insert(files, dir .. "/config.yml")
  end
  if vim.fn.executable("delta") == 1 then
    table.insert(files, vim.fn.stdpath("config") .. "/lazygit/delta.yml")
  end
  if #files > 0 then
    vim.env.LG_CONFIG_FILE = table.concat(files, ",")
  end
end

function M.setup()
  set_lazygit_config()
  -- A pull or rebase in another process moves the commit to compare with.
  vim.api.nvim_create_autocmd({ "FocusGained", "TermClose" }, {
    group = vim.api.nvim_create_augroup("pr_review", {}),
    callback = vim.schedule_wrap(apply_all),
  })
end

return M
