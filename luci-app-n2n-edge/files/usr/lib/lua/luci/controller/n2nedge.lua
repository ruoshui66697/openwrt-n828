-- N2N Edge page for the conf-based firmware (no UCI backend).
module("luci.controller.n2nedge", package.seeall)

local sys      = require "luci.sys"
local http     = require "luci.http"
local template = require "luci.template"
local fs       = require "nixio.fs"

local CONF = "/etc/n2n/edge.conf"
local FORM = "/tmp/n2n-edge.form"
local APPLY = "/usr/libexec/n2n-edge-apply"

function index()
    entry({"admin", "services", "n2nedge"},
          call("action_edit"), _("N2N 客户端"), 60).leaf = true
end

local function esc(s)
    return (s or ""):gsub("&", "&amp;")
                    :gsub("<", "&lt;")
                    :gsub(">", "&gt;")
                    :gsub('"', "&quot;")
end

local function clean(s)
    return (s or ""):gsub("[\r\n]", "")
end

local function confval(key)
    local f = io.open(CONF, "r")
    if not f then return "" end
    for line in f:lines() do
        local v = line:match("^%s*%-" .. key .. "[%s=]+(.+)%s*$")
        if v then
            f:close()
            return v
        end
    end
    f:close()
    return ""
end

function action_edit()
    local err = nil
    local v = {
        c = clean(confval("c")),
        k = clean(confval("k")),
        l = clean(confval("l")),
        a = clean(confval("a")),
    }

    if http.formvalue("save") then
        v.c = clean(http.formvalue("community"))
        v.k = clean(http.formvalue("key"))
        v.l = clean(http.formvalue("supernode"))
        v.a = clean(http.formvalue("ip"))

        if v.c == "" or v.k == "" or v.l == "" or v.a == "" then
            err = "四项都不能为空"
        elseif v.k:find("%s") then
            err = "密钥不能包含空格或制表符"
        elseif not (v.l:match("^[%w%.%-]+:%d+$") or v.l:match("^[%w%.%-]+$")) then
            err = "Supernode 请填 域名:端口（或域名）"
        else
            fs.writefile(FORM, v.c .. "\n" .. v.k .. "\n" .. v.l .. "\n" .. v.a .. "\n")
            sys.call(APPLY .. " >/dev/null 2>&1")
            http.redirect(http.getenv("REQUEST_URI") or
                          "/cgi-bin/luci/admin/services/n2nedge")
            return
        end
    end

    template.render("n2nedge/edit", {
        c = esc(v.c), k = esc(v.k), l = esc(v.l), a = esc(v.a),
        err = err and esc(err) or nil,
    })
end
