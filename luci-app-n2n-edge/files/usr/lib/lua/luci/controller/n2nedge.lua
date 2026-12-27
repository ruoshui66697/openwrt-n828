-- LuCI controller：N2N 客户端（挂在「服务」下）
--
-- 分工：
--   状态区  -> 每次打开页面实时读进程 / 接口 / 系统日志，不靠 conf 文本判断运行
--   四个框  -> 从 edge.conf 回填上次保存的值（conf 是唯一持久化处）
--   保存    -> 写 4 行表单交给 /usr/libexec/n2n-edge-apply，再回显结果

module("luci.controller.n2nedge", package.seeall)

local CONF   = "/etc/n2n/edge.conf"
local FORM   = "/tmp/n2n-edge.form"
local RESULT = "/tmp/n2n-edge.result"
local RC     = "/tmp/n2n-edge.rc"
local APPLY  = "/usr/libexec/n2n-edge-apply"
local IFNAME = "n2n0"

-- 双 STA 切换页面（与 N2N 同在「服务」菜单下）
local WF_FORM   = "/tmp/wifi-failover.form"
local WF_RESULT = "/tmp/wifi-failover.result"
local WF_RC     = "/tmp/wifi-failover.rc"
local WF_APPLY  = "/usr/libexec/wifi-failover-apply"

function index()
    -- 上级菜单从「网络」改回「服务」；菜单文字保持 N2N 客户端
    entry({"admin", "services", "n2nedge"}, call("action_edit"), _("N2N 客户端"), 90)
    -- 双 STA 切换：服务菜单下同级独立项，与 N2N 并排
    entry({"admin", "services", "wififailover"}, call("action_wififailover"), _("双STA切换"), 91)
end

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function one_line(s)
    -- 表单值不能带换行，否则会多出第 5 行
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

-- ---------- 表单回填：读 conf，但只用来填四个框 ----------
local function plain_ip(a)
    local s = tostring(a or "")
    s = s:gsub("^%s*static:%s*", "")     -- 去掉 apply 加的 static: 前缀
    s = s:gsub("/%d+%s*$", "")           -- 去掉 /24，框里只留纯 IP
    return trim(s)
end

local function conf_values()
    local v = { c = "", k = false, l = "", a = "", d = "", r = false,
                u = "", g = "", m = "", f = false, eqform = false,
                k_plain = "" }
    local body = read_file(CONF)
    if not body then return v end
    for line in body:gmatch("[^\r\n]+") do
        local ln = trim(line)
        if ln ~= "" and ln:sub(1, 1) ~= "#" then
            -- 兼容 "-x 值"（正确写法）与 "-x=值"（旧的错误写法）
            local key, sep, val = ln:match("^%-([A-Za-z]+)([=:]?)(.*)$")
            if key then
                val = trim(val or "")
                if sep == "=" then v.eqform = true end
                if     key == "c" then v.c = val
                elseif key == "k" then v.k = (val ~= ""); v.k_plain = val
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

-- ---------- 实时状态：全部来自进程 / 内核 / 系统日志 ----------
local function live_status()
    local s = {}

    local pid = sh("pidof n2n-edge"):match("%d+") or ""
    s.pid = pid
    s.running = (pid ~= "")
    s.uid = "-"
    s.cmdline = ""

    if s.running then
        local st = read_file("/proc/" .. pid .. "/status") or ""
        s.uid = st:match("Uid:%s*(%d+)") or "-"          -- 真实 UID，不从 conf 推
        local cl = read_file("/proc/" .. pid .. "/cmdline")
        if cl then
            local ok, out = pcall(function() return (cl:gsub("%z", " ")) end)
            s.cmdline = trim(ok and out or cl)
        end
    end

    local ipout = sh("ip -4 addr show " .. IFNAME)
    local ip = ipout:match("inet%s+(%d+%.%d+%.%d+%.%d+/%d+)")
    if not ip then
        local legacy = sh("ifconfig " .. IFNAME .. " | grep 'inet addr'")
        local a = legacy:match("inet addr:(%d+%.%d+%.%d+%.%d+)")
        local m = legacy:match("Mask:(%S+)")
        if a then ip = a .. (m and (" / " .. m) or "") end
    end
    s.ifname = IFNAME
    s.addr = ip or "未获取到地址"
    s.mtu = sh("cat /sys/class/net/" .. IFNAME .. "/mtu")
    if s.mtu == "" then s.mtu = "-" end
    s.rx = sh("cat /sys/class/net/" .. IFNAME .. "/statistics/rx_packets")
    s.tx = sh("cat /sys/class/net/" .. IFNAME .. "/statistics/tx_packets")
    if s.rx == "" then s.rx = "-" end
    if s.tx == "" then s.tx = "-" end

    local log = sh("logread | grep -iE 'edge <<<|supernode not responding' | tail -1")
    if log == "" then
        s.super_ok, s.super_msg = nil, "无最近记录"
    elseif log:find("supernode not responding") then
        s.super_ok, s.super_msg = false, "supernode 未响应（注册包未发出）"
    elseif log:find("edge <<<") then
        s.super_ok, s.super_msg = true, "已连上 supernode"
    else
        s.super_ok, s.super_msg = nil, log
    end

    return s
end

local function last_result()
    local rc = trim(read_file(RC) or "")
    local msg = trim(read_file(RESULT) or "")
    if rc == "" and msg == "" then return nil, nil end
    return (rc == "0"), msg
end

local function collect()
    local live = live_status()
    local cv = conf_values()
    return {
        running   = live.running,
        pid       = live.pid,
        uid       = live.uid,
        cmdline   = live.cmdline,
        ifname    = live.ifname,
        addr      = live.addr,
        mtu       = live.mtu,
        rx        = live.rx,
        tx        = live.tx,
        super_ok  = live.super_ok,
        super_msg = live.super_msg,
        conf      = cv,                       -- 兼容尚未更新的模板，不参与运行判定
        conf_ok   = (read_file(CONF) ~= nil),
        vals      = {                        -- 四个框回填值（密钥为明文）
            c = cv.c,
            k = cv.k_plain,
            l = cv.l,
            a = plain_ip(cv.a),
        },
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
        -- 主备切换三项：随四框一起交给 apply，绝不写进 edge.conf
        local fo = one_line(http.formvalue("failover"))
        local bk = one_line(http.formvalue("backup"))
        local pe = one_line(http.formvalue("peer"))
        if fo ~= "1" then fo = "0" end

        local f = io.open(FORM, "w")
        if f then
            f:write(c, "\n", k, "\n", l, "\n", a, "\n",
                    fo, "\n", bk, "\n", pe, "\n")
            f:close()

            os.remove(RESULT)
            os.remove(RC)
            os.execute(APPLY .. " > " .. RESULT .. ".tmp 2>&1")
            local stdout = trim(read_file(RESULT .. ".tmp") or "")

            -- apply 自己写 RC / RESULT；这里只兜底「apply 根本没跑起来」
            if not read_file(RC) then
                local r = io.open(RC, "w")
                if r then r:write("1\n"); r:close() end
            end
            if not read_file(RESULT) then
                local out = io.open(RESULT, "w")
                if out then
                    out:write(stdout ~= "" and (stdout .. "\n")
                                          or "保存失败：apply 未返回原因。\n")
                    out:close()
                end
            end
            os.remove(RESULT .. ".tmp")
        else
            local out = io.open(RESULT, "w")
            if out then out:write("保存失败：无法写入临时表单文件。\n"); out:close() end
            local r = io.open(RC, "w")
            if r then r:write("1\n"); r:close() end
        end

        -- 父级已改回 services，重定向必须同步，否则保存后跳到不存在的网络路径
        http.redirect(disp.build_url("admin", "services", "n2nedge"))
        return
    end

    local ok, msg = last_result()
    local st = collect()
    tpl.render("n2nedge/edit", {
        status     = st,
        vals       = st.vals,
        result_ok  = ok,
        result_msg = msg,
    })
end

-- ==================================================================
-- 双 STA 切换页面
--   * 只读遍历 /etc/config/wireless 的 wifi-iface 段名，绝不写 wireless
--   * 0 / 1 个段时启用框置灰；2 个及以上才允许启用
--   * 段名与脚本内固定值 wifinet0 / wifinet1 不一致时给黄字提醒
--   * 保存：写 3 行表单交给 wifi-failover-apply，再回显结果
-- ==================================================================
function action_wififailover()
    local http = require "luci.http"
    local tpl  = require "luci.template"
    local disp = require "luci.dispatcher"
    local uci  = require "luci.model.uci"

    local cur = uci.cursor()

    local ifaces = {}
    cur:foreach("wireless", "wifi-iface", function(s)
        ifaces[#ifaces + 1] = s[".name"]
    end)
    local has0, has1 = false, false
    for _, v in ipairs(ifaces) do
        if v == "wifinet0" then has0 = true end
        if v == "wifinet1" then has1 = true end
    end

    local function wf_get(k, d)
        local v = cur:get("wifi_failover", "main", k)
        if v == nil or v == "" then return d end
        return tostring(v)
    end

    if http.formvalue("save") then
        local en = (http.formvalue("enabled") == "1") and "1" or "0"
        local iv = one_line(http.formvalue("interval"))
        local lo = (http.formvalue("led_off") == "1") and "1" or "0"
        if iv == "" then iv = "180" end

        local f = io.open(WF_FORM, "w")
        if f then
            f:write(en, "\n", iv, "\n", lo, "\n")
            f:close()
            os.remove(WF_RESULT)
            os.remove(WF_RC)
            os.execute(WF_APPLY .. " > " .. WF_RESULT .. ".tmp 2>&1")
            local stdout = trim(read_file(WF_RESULT .. ".tmp") or "")
            if not read_file(WF_RC) then
                local r = io.open(WF_RC, "w")
                if r then r:write("1\n"); r:close() end
            end
            if not read_file(WF_RESULT) then
                local out = io.open(WF_RESULT, "w")
                if out then
                    out:write(stdout ~= "" and (stdout .. "\n")
                                          or "保存失败：apply 未返回原因。\n")
                    out:close()
                end
            end
            os.remove(WF_RESULT .. ".tmp")
        else
            local out = io.open(WF_RESULT, "w")
            if out then out:write("保存失败：无法写入临时表单文件。\n"); out:close() end
            local r = io.open(WF_RC, "w")
            if r then r:write("1\n"); r:close() end
        end
        http.redirect(disp.build_url("admin", "services", "wififailover"))
        return
    end

    -- ---- 当前状态（只读 /tmp/wifi_failover.state；估算版，不做精确倒计时）----
    -- 状态文件四行 shell 赋值：ACTIVE_IFACE / ACTIVE_NET / LAST_SWITCH / FAIL_COUNT
    -- 页面不在本处探网，FAIL_COUNT>0 只表示"上次检测不通"的间接信号。
    local st, st_exists = {}, false
    local sf = io.open("/tmp/wifi_failover.state", "r")
    if sf then
        for line in sf:lines() do
            local k, v = line:match('^([%w_]+)%s*=%s*"?([^"]*)"?%s*$')
            if k and v then st[k] = v; st_exists = true end
        end
        sf:close()
    end

    local iv = tonumber(interval) or 180
    if iv < 30 then iv = 30 end
    if iv > 3600 then iv = 3600 end

    local st_active = st.ACTIVE_IFACE
    local st_role = ""
    if st_active == "wifinet0" then st_role = "（主）"
    elseif st_active == "wifinet1" then st_role = "（备）"
    elseif st_active and st_active ~= "" then st_role = "（非固定段名）" end
    if not st_active or st_active == "" then st_active = "wifinet0（脚本默认值）" end

    local st_fail = tonumber(st.FAIL_COUNT) or 0
    if st_fail < 0 then st_fail = 0 end
    if st_fail > 3 then st_fail = 3 end

    local st_eta
    if st_fail <= 0 then
        st_eta = "上次检测通过，计数已清零，不计切换倒计时"
    else
        local left = 3 - st_fail
        if left < 1 then left = 1 end
        st_eta = string.format("还差 %d 次不通才触发切换，约 %d~%d 分钟（每 %d 秒一轮）",
            left, math.floor((left - 1) * iv / 60), math.floor(left * iv / 60), iv)
    end

    -- 冷却期用墙钟算：设备无电池、首次联网 NTP 前跳时该行会显示"已过"，仅影响显示
    local st_cooldown = ""
    local ls = tonumber(st.LAST_SWITCH) or 0
    if ls > 0 then
        local cd = 600 - (os.time() - ls)
        if cd > 0 then
            st_cooldown = string.format("切换冷却中：约 %d 分钟后才重新开始累计失败（时间以设备时钟为准）",
                math.floor(cd / 60) + 1)
        end
    end

    -- 段数不足或名字不齐时，循环本轮不跑脚本，state 是上次记录，须标陈旧
    local st_stale = (enabled == "1") and (not can_enable or not hardcoded_ok)
    local enabled_disp = (enabled == "1") and "启用" or "停用"

    local ok, msg
    local rc = trim(read_file(WF_RC) or "")
    local rm = trim(read_file(WF_RESULT) or "")
    if rc ~= "" or rm ~= "" then ok, msg = (rc == "0"), rm end

    tpl.render("n2nedge/wififailover", {
        ifaces       = ifaces,
        n_ifaces     = #ifaces,
        can_enable   = (#ifaces >= 2),
        hardcoded_ok = (has0 and has1),
        enabled      = wf_get("enabled", "0"),
        interval     = wf_get("interval", "180"),
        led_off      = wf_get("led_off", "0"),
        result_ok    = ok,
        st_exists    = st_exists,
        st_active    = st_active,
        st_role      = st_role,
        st_fail      = tostring(st_fail),
        st_eta       = st_eta,
        st_cooldown  = st_cooldown,
        st_stale     = st_stale,
        enabled_disp = enabled_disp,
        result_msg   = msg,
    })
end
