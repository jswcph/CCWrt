module("luci.controller.tkbind", package.seeall)

function index()
	entry({"admin", "services", "tkbind"}, call("action_index"), "TK 节点绑定", 90)
end

local function run(cmd)
	local f = io.popen(cmd .. " 2>&1")
	if not f then return "(无法执行 " .. cmd .. ")" end
	local out = f:read("*a") or ""
	f:close()
	return out
end

-- Subnet string from an interface's ipaddr/netmask, or nil.
local function subnet_of(ip, nm)
	if not ip then return nil end
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	local m1, m2, m3, m4 = (nm or "255.255.255.0")
		:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not m1 then m1, m2, m3, m4 = 255, 255, 255, 0 end
	local ip_o, nm_o = { tonumber(a), tonumber(b), tonumber(c), tonumber(d) },
		{ tonumber(m1), tonumber(m2), tonumber(m3), tonumber(m4) }
	local prefix, net = 0, {}
	for k = 1, 4 do
		local o = nm_o[k]
		while o > 0 do prefix = prefix + o % 2; o = math.floor(o / 2) end
		-- contiguous mask: masked octet = ip - ip % block size
		net[k] = ip_o[k] - ip_o[k] % (256 - nm_o[k])
	end
	return table.concat(net, ".") .. "/" .. prefix
end

-- All imported nodes (id + remarks), current TK bindings and the
-- actual SSID / interface / subnet of each slot, read live from config.
-- Renaming an SSID or interface, or changing the interface IP, in LuCI
-- shows up here on refresh; binding is by ACL slot number internally
-- and is unaffected by renames.
local function tk_count()
	local f = io.open("/etc/tk-count", "r")
	local n = f and tonumber(f:read("*l")) or 10
	if f then f:close() end
	if n ~= 5 and n ~= 10 then n = 10 end
	return n
end

local function load_state()
	local uci = require("luci.model.uci").cursor()
	local nodes, bound, ssids, ifaces, subnets = {}, {}, {}, {}, {}
	uci:foreach("passwall", "nodes", function(s)
		-- shunt / balancing meta nodes (incl. default 分流总节点) are
		-- not real imported nodes; keep them out of the dropdown
		if s.protocol ~= "_shunt" and s.protocol ~= "_balancing" then
			nodes[#nodes + 1] = { id = s[".name"], remarks = s.remarks or s[".name"] }
		end
	end)
	local by_iface = {}
	uci:foreach("wireless", "wifi-iface", function(s)
		if s.network and s.ssid and not by_iface[s.network] then
			by_iface[s.network] = s.ssid
		end
	end)
	for i = 1, tk_count() do
		bound[i] = uci:get("passwall", "tk_acl_" .. i, "node") or ""
		local wsec = string.format("tk%02d", i)
		ifaces[i] = uci:get("wireless", wsec, "network")
			or uci:get("passwall", "tk_acl_" .. i, "interface")
			or ("wifi" .. i)
		ssids[i] = uci:get("wireless", wsec, "ssid")
			or by_iface[ifaces[i]]
			or string.format("TK%02d", i)
		local src = uci:get("passwall", "tk_acl_" .. i, "sources")
		if type(src) == "table" then src = src[1] end
		subnets[i] = subnet_of(uci:get("network", ifaces[i], "ipaddr"),
				uci:get("network", ifaces[i], "netmask"))
			or src
			or ("192.168." .. (10 + i) .. ".0/24")
	end
	return nodes, bound, ssids, ifaces, subnets
end

-- Manual generation only (no auto preset at boot): tk-setup with an
-- explicit count, then reload services so the SSIDs/interfaces/
-- DHCP/firewall/ACL take effect immediately.
-- Shrinking disables slots 6-10 without deleting config/bindings.
local function reload_all()
	return run("{ "
		.. "/etc/init.d/network reload >/dev/null 2>&1 || /etc/init.d/network restart >/dev/null 2>&1; "
		.. "wifi reload >/dev/null 2>&1 || wifi up >/dev/null 2>&1; "
		.. "/etc/init.d/dnsmasq restart >/dev/null 2>&1; "
		.. "/etc/init.d/firewall reload >/dev/null 2>&1; "
		.. "/etc/init.d/passwall restart >/dev/null 2>&1; "
		.. "echo '已重新加载网络/无线/DHCP/防火墙/PassWall，即时生效。'; }")
end

local function generate(n)
	local out = run("/usr/bin/tk-setup " .. n)
	return out .. reload_all()
end

-- Clear all TK links entirely (SSID/interface/DHCP/ACL deleted,
-- default SSID and imported nodes kept), then reload.
local function clear_links()
	local out = run("/usr/bin/tk-setup --clear")
	return out .. reload_all()
end

function action_index()
	local http = require "luci.http"
	local disp = require "luci.dispatcher"
	local result = nil
	if http.formvalue("gen5") then
		result = generate(5)
	elseif http.formvalue("gen10") then
		result = generate(10)
	elseif http.formvalue("clearlinks") then
		result = clear_links()
	elseif http.formvalue("bind") then
		result = run("/usr/bin/tk-bind")
	elseif http.formvalue("unbind") then
		result = run("/usr/bin/tk-bind --unbind")
	elseif http.formvalue("save") then
		local pairs = {}
		for i = 1, tk_count() do
			local v = http.formvalue("tk" .. i) or "none"
			-- node ids are plain section names; reject anything else
			if v ~= "none" and not v:match("^[%w_%-]+$") then v = "none" end
			pairs[#pairs + 1] = i .. ":" .. v
		end
		result = run("/usr/bin/tk-bind --set-all " .. table.concat(pairs, " "))
	end
	local nodes, bound, ssids, ifaces, subnets = load_state()
	luci.template.render("tkbind", {
		nodes = nodes,
		bound = bound,
		ssids = ssids,
		ifaces = ifaces,
		subnets = subnets,
		count = tk_count(),
		result = result,
		token = disp.context.authtoken,
	})
end
