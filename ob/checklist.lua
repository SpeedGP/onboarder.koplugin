--[[
The checklist itself. Edit this file to change what the app asks for;
the screens are built from it.

Phases hold sections (tabs). Section kinds:
  form    - fields laid out in rows, with a handwritten notes area below
  diagram - dotted drawing page with a stamp key (multiple pages)
  notes   - big lined handwriting page (multiple pages)

Field types:
  ink     - handwritten box (w = share of the row: 1, 1/2, 1/3, 1/4, 2/3, 3/4)
  choice  - tap one option (tap again to clear)
  check   - checkbox
  header  - bold sub-heading across the row
  help    - gray tip box (not counted toward progress)

Optional section keys:
  tag          - photo tag prefix, e.g. "FW" -> ACME-FW01
  repeat_label - section repeats ("Printer 1 of 3", "+ Add printer")
]]

local HALF, THIRD, QUARTER = 1 / 2, 1 / 3, 1 / 4

local function ink(id, label, w) return { id = id, type = "ink", label = label, w = w or 1 } end
local function choice(id, label, options) return { id = id, type = "choice", label = label, options = options, w = 1 } end
local function check(id, label, w) return { id = id, type = "check", label = label, w = w or HALF } end
local function header(text) return { type = "header", label = text, w = 1 } end
local function help(text) return { type = "help", label = text, w = 1 } end

-- Lists of checkboxes, two per row.
local function checks(prefix, labels, w)
    local out = {}
    for i, label in ipairs(labels) do out[#out + 1] = check(prefix .. i, label, w) end
    return out
end

local function concat(...)
    local out = {}
    for _, t in ipairs({ ... }) do
        for _, v in ipairs(t) do out[#out + 1] = v end
    end
    return out
end

local CONNECTION = { "Fiber", "Cable", "DSL", "5G / LTE", "Satellite", "Other" }

local function wanFields(p)
    return {
        choice(p .. "type", "Connection type", CONNECTION),
        ink(p .. "provider", "Provider", HALF), ink(p .. "account", "Account #", HALF),
        ink(p .. "support", "Support phone", THIRD), ink(p .. "static", "Static IPs / gateway", THIRD),
        ink(p .. "modem", "Modem make / model", THIRD),
    }
end

local function vlanRows(n)
    local out = {}
    for i = 1, n do
        out[#out + 1] = ink("id" .. i, "VLAN ID", QUARTER)
        out[#out + 1] = ink("name" .. i, "Name / purpose", QUARTER)
        out[#out + 1] = ink("subnet" .. i, "Subnet / gateway", HALF)
    end
    return out
end

local phases = {
    {
        id = "walkthrough",
        title = "Walkthrough",
        sections = {
            { id = "overview", title = "Overview", fields = {
                header("Counts"),
                ink("users", "Users", QUARTER), ink("computers", "Computers", QUARTER),
                ink("printers", "Printers", QUARTER), ink("phones", "Phones", QUARTER),
                header("Site"),
                ink("contact", "Main contact", HALF), ink("contact_phone", "Contact phone / email", HALF),
                header("EMR / practice software"),
                ink("emr", "EMR provider", HALF), ink("emr_support", "Vendor support contact", HALF),
                header("Phone system"),
                choice("phone_type", "Type", { "Hosted VoIP", "On-site PBX", "Teams / softphone", "Analog lines" }),
                ink("phone_provider", "Provider", HALF), ink("phone_vlan", "Voice VLAN tag", QUARTER),
                ink("phone_model", "Phone model", QUARTER),
            } },
            { id = "modem", title = "Modem / ISP", tag = "MDM", fields = concat(
                { header("Primary connection") }, wanFields("p_"),
                { header("Backup connection") }, wanFields("b_"),
                { choice("failover", "How does it fail over?",
                    { "Firewall dual WAN", "SD-WAN", "Cellular router", "Manual swap", "No backup" }) }
            ) },
            { id = "firewall", title = "Firewall", tag = "FW", fields = {
                ink("model", "Make / model", HALF), ink("serial", "Serial / asset tag", HALF),
                ink("lan_ip", "LAN IP", THIRD), ink("wan_ip", "WAN IP(s)", THIRD), ink("firmware", "Firmware", THIRD),
                choice("mgmt", "Managed from", { "Cloud portal", "Local only", "Unknown" }),
                choice("vpn", "VPN in use?", { "Yes", "No", "Unknown" }),
                ink("forwards", "Port forwards / open services", 1),
                check("admin_ok", "Admin access confirmed", HALF), check("licensed", "Subscription / license current", HALF),
            } },
            { id = "switches", title = "Switches", tag = "SW", repeat_label = "Switch", fields = {
                ink("location", "Location", HALF), ink("model", "Make / model", HALF),
                choice("managed", "Type", { "Managed", "Unmanaged", "Unknown" }),
                ink("ports", "Ports", QUARTER), ink("ip", "IP", QUARTER), ink("serial", "Serial / asset tag", HALF),
            } },
            { id = "wifi", title = "Wi-Fi", tag = "AP", fields = {
                ink("ap_count", "AP count", QUARTER), ink("brand", "Brand / controller", 3 / 4),
                ink("ssids", "SSIDs", 1),
                choice("guest", "Guest network", { "Yes, isolated", "Yes, not isolated", "No guest" }),
                ink("problems", "Coverage problems", 1),
            } },
            { id = "vlans", title = "VLANs", fields = vlanRows(6) },
            { id = "servers", title = "Servers", tag = "SRV", repeat_label = "Server", fields = {
                ink("name", "Name", THIRD), ink("role", "Role(s)", 2 / 3),
                choice("kind", "Type", { "Physical", "VM", "Host", "Cloud" }),
                ink("os", "OS", HALF), ink("model", "Make / model", HALF),
                ink("serial", "Serial / asset tag", HALF), ink("ip", "IP", HALF),
            } },
            { id = "backup", title = "Backup", tag = "BKP", fields = {
                ink("model", "Appliance make / model", HALF), ink("location", "Location", HALF),
                ink("covers", "What it backs up", 1),
                ink("offsite", "Offsite / cloud copy", HALF), ink("retention", "Retention", HALF),
                ink("last_test", "Last restore test", HALF), ink("managed_by", "Managed by", HALF),
                ink("serial", "Serial / asset tag", HALF),
            } },
            { id = "nas", title = "NAS", tag = "NAS", repeat_label = "NAS", fields = {
                ink("model", "Make / model", HALF), ink("ip", "IP", HALF),
                ink("capacity", "Capacity / free", HALF), ink("serial", "Serial / asset tag", HALF),
                ink("contents", "What's on it", 1),
            } },
            { id = "ups", title = "UPS / Closet", tag = "UPS", fields = {
                ink("model", "UPS make / model", HALF), ink("battery", "Runtime / battery age", HALF),
                ink("load", "What's plugged in", 1),
                ink("closet", "Closet / rack location", HALF), ink("access", "Who has access", HALF),
                check("labeled", "Patch panel labeled", HALF), check("rack_photo", "Rack photo taken", HALF),
            } },
            { id = "printers", title = "Printers", tag = "PRN", repeat_label = "Printer", fields = {
                ink("location", "Location", THIRD), ink("model", "Make / model", THIRD), ink("ip", "IP address", THIRD),
                ink("serial", "Serial number", THIRD), ink("asset", "Asset tag", THIRD), ink("lease_asset", "Lease asset tag", THIRD),
                choice("connection", "Connection", { "Network", "USB", "Wi-Fi" }),
                choice("found_via", "Found IP via", { "Front panel", "Config page", "Sticker", "DHCP lease", "PC ports" }),
                ink("scan_to", "Scan to", HALF), ink("lease_vendor", "Lease vendor / phone", HALF),
                help("Where to find the IP at the printer: (1) Front panel: Settings / Setup > Network > TCP/IP, or the Wi-Fi / Ethernet status screen. (2) Print a network configuration page (Reports menu, or hold the Info / Wireless button). (3) Stickers from the old IT company or copier vendor. (4) Firewall DHCP leases: match the name or MAC. (5) A PC that prints to it: Printer properties > Ports. (6) Copier lease vendor's service sticker."),
            } },
            { id = "oldit", title = "Old IT", fields = {
                ink("company", "Company", HALF), ink("contact", "Contact name", HALF),
                ink("contact_info", "Phone / email", 1),
                header("Remote access tools seen"),
                check("ra_screenconnect", "ScreenConnect", QUARTER), check("ra_teamviewer", "TeamViewer", QUARTER),
                check("ra_anydesk", "AnyDesk", QUARTER), check("ra_splashtop", "Splashtop", QUARTER),
                check("ra_rmm", "Their RMM agent", HALF), ink("ra_other", "Other", HALF),
                ink("admins", "Known admin accounts", 1),
                choice("handover", "Handover docs / passwords promised?", { "Yes", "No", "Asked, waiting" }),
            } },
            { id = "diagram", title = "Diagram", kind = "diagram" },
            { id = "notes", title = "Notes", kind = "notes" },
        },
    },
    {
        id = "onboarding",
        title = "Onboarding",
        sections = {
            { id = "runbook", title = "Runbook received", fields = concat(
                { help("Check each login once it is in the runbook / vault. Never write passwords in this app.") },
                checks("rb", { "Domain / AD admin", "M365 / Entra admin", "Firewall", "Wi-Fi",
                    "ISP portal", "Server / local admin", "Backup appliance", "Switches / APs",
                    "Printers / copier admin", "EMR admin" }),
                { ink("rb_other", "Other", 1) }
            ) },
            { id = "accounts", title = "Accounts", fields = checks("acct", {
                "AD admin created", "Entra / M365 admin created", "GDAP relationship", "MFA service (optional)",
                "Firewall admin created", "Documentation + vault entry",
            }) },
            { id = "datto", title = "Datto installs", fields = concat(
                checks("dt", { "Datto RMM: workstations", "Datto RMM: servers", "Datto EDR / AV",
                    "Backup agents (if in scope)" }),
                { ink("agents", "Agents installed", QUARTER), ink("expected", "Computers counted", QUARTER),
                    check("dt_match", "Counts match", HALF) }
            ) },
            { id = "remove", title = "Remove old IT", fields = checks("rm", {
                "Their RMM / remote tools uninstalled", "Their AV / backup agents removed",
                "GDAP / partner relationship removed", "Their accounts disabled (AD, Entra, firewall, portals)",
                "All admin passwords reset", "Wi-Fi passwords changed",
                "Firewall rules / forwards to them removed", "Forwarding rules + unknown admins checked",
            }) },
        },
    },
    {
        id = "hardening",
        title = "Hardening",
        sections = {
            { id = "scripts", title = "Lockdown scripts", fields = (function()
                local out = { help("Placeholder rows: replace with the HSSW script names in ob/checklist.lua.") }
                for i = 1, 6 do
                    out[#out + 1] = check("s" .. i, "Script " .. i .. " ran", HALF)
                    out[#out + 1] = ink("s" .. i .. "_date", "Date", QUARTER)
                    out[#out + 1] = ink("s" .. i .. "_by", "By", QUARTER)
                end
                return out
            end)() },
            { id = "verify", title = "Sign-off", fields = {
                check("v_agents", "All agents reporting", HALF), check("v_backup", "Backup job succeeded", HALF),
                check("v_mfa", "MFA working for admins", HALF), check("v_docs", "Documentation complete", HALF),
                ink("signoff", "Client sign-off", 1),
            } },
        },
    },
}

local Checklist = { phases = phases, byPhase = {} }
for _, p in ipairs(phases) do
    Checklist.byPhase[p.id] = p
    p.byId = {}
    for _, s in ipairs(p.sections) do
        s.kind = s.kind or "form"
        p.byId[s.id] = s
    end
end

-- Field types that count toward a section's progress.
Checklist.countable = { ink = true, choice = true, check = true }

return Checklist
