-- ssh to the phone's Termux sshd, the same way as the ssh host `phone` (ssh/phone.conf): through
-- bin/phone-proxy, over Wi-Fi (phone = default gateway) by default, over USB with PHONE_LINK=usb.
local M = {}

M.user = vim.env.PHONE_SSH_USER or "user"
M.remote = M.user .. "@phone"

local function proxy()
  return vim.fn.stdpath("config") .. "/bin/phone-proxy"
end

-- ssh options, as a list (prepend "ssh" and append M.remote and a command).
function M.ssh_opts()
  return { "-o", "ProxyCommand=" .. proxy(), "-o", "HostKeyAlias=phone", "-o", "ConnectTimeout=10" }
end

-- The ssh command as one string, for rsync -e.
function M.ssh_cmd()
  return "ssh " .. table.concat(M.ssh_opts(), " ")
end

return M
