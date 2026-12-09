-- LuCI controller for the N2N edge page.
-- The page writes 4 values through /usr/libexec/n2n-edge-apply; everything
-- else shown here is read-only status (no UCI, no config edits from Lua).

module("luci.controller.n2nedge", package.seeall)

local CONF   = "/etc/n2n/edge.conf"
local FORM   = "/tmp/n2n-edge.form"
local RESULT = "/tmp/n2n-edge.result"
local RC     = "/tmp/n2n-edge.rc"
local APPLY  = "/usr/libexec/n2n-edge-apply"
local IFNAME = "n2n0"

function index()
    entry({"admin", "network", "n2nedge"}, call("action_edit"), _("N2N 客户端"), 90)
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function one_line(s)
    -- a form value must never inject an extra line into the 4-line form file
    return (tostring(s or ""):gsub("[\r\n]", ""))
end

local function sh(cmd)
    local f = io.popen(cmd .. " 2>/dev/null")
    if not f then return "" end
    local out = f:read("*a") or ""
    f:close()
    return trim(out)
end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a") or ""
    f:close()
    return s
end

local function conf_values()
    local v = { c = "", k = false, l = "", a = "", d = "", r = false,
                u = "", g = "", m = "", f = false }
    local body = read_file(CONF)
    if not body then return v end
    for line in body:gmatch("[^\r\n]+") do
        local ln = trim(line)
        if ln ~= "" and ln:sub(1, 1) ~= "#" then
            local key, val = ln:match("^%-([A-Za-z]+)%s*[=:]?%s*(.*)$")
            if key then
                val = trim(val or "")
                if     key == "c" then v.c = val
                elseif key == "k" then v.k = (val ~= "")
                elseif key == "l" then v.l = val
                elseif key == "a" then v.a = val
                elseif key == "d" then v.d = val
                elseif key == "u" then v.u = val
                elseif key == "g" then v.g = val
                elseif key == "m" then v.m = val
                elseif key == "r" then v.r = true
                elseif key == "f" then v.f = true
                end
            end
        end
    end
    return v
end

local function running()
    local pid = sh("pidof n2n-edge")
    if pid == "" then return false, "" end
    return true, (pid:match("%d+") or pid)
end

local function iface()
    local addr = sh("ip -4 addr show " .. IFNAME)
    local ip = addr:match("inet%s+(%d+%.%d+%.%d+%.%d+/%d+)")
    if not ip then
        local legacy = sh("ifconfig " .. IFNAME .. " | grep 'inet addr'")
        local a = legacy:match("inet addr:(%d+%.%d+%.%d+%.%d+)")
        local m = legacy:match("Mask:(%S+)")
        if a then ip = a .. (m and (" / " .. m) or "") end
    end
    local mtu = sh("cat /sys/class/net/" .. IFNAME .. "/mtu")
    if mtu == "" then mtu = "-" end
    return IFNAME, (ip or "未获取到地址"), mtu
end

local function last_result()
    local rc  = trim(read_file(RC) or "")
    local msg = trim(read_file(RESULT) or "")
    if rc == "" and msg == "" then return nil, nil end
    return (rc == "0"), msg
end

local function collect()
    local ok, pid = running()
    local name, addr, mtu = iface()
    return {
        running = ok,
        pid     = pid,
        ifname  = name,
        addr    = addr,
        mtu     = mtu,
        conf    = conf_values(),
        conf_ok = (read_file(CONF) ~= nil),
    }
end

function action_edit()
    local http = require "luci.http"
    local tpl  = require "luci.template"
    local disp = require "luci.dispatcher"

    if http.formvalue("save") then
        local c = one_line(http.formvalue("c"))
        local k = one_line(http.formvalue("k"))
        local l = one_line(http.formvalue("l"))
        local a = one_line(http.formvalue("a"))

        local f = io.open(FORM, "w")
        if f then
            f:write(c, "\n", k, "\n", l, "\n", a, "\n")
            f:close()
            os.execute(APPLY .. " > " .. RESULT .. ".tmp 2>&1; echo $? > " .. RC)
            local stdout = trim(read_file(RESULT .. ".tmp") or "")
            local msg = trim(read_file(RESULT) or "")
            if msg == "" then
                local out = io.open(RESULT, "w")
                if out then out:write(stdout, "\n"); out:close() end
            end
            os.remove(RESULT .. ".tmp")
        else
            local out = io.open(RESULT, "w")
            if out then out:write("保存失败：无法写入临时表单文件。\n"); out:close() end
            local r = io.open(RC, "w")
            if r then r:write("1\n"); r:close() end
        end
        http.redirect(disp.build_url("admin", "network", "n2nedge"))
        return
    end

    local ok, msg = last_result()
    tpl.render("n2nedge/edit", {
        status     = collect(),
        result_ok  = ok,
        result_msg = msg,
    })
end
