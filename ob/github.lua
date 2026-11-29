--[[--
GitHub contents API client: read, plus put() (added for Onboarder) to create files.

`request(req)` does the HTTP: it gets { url, method, headers } and returns
(status code, body). main.lua passes one built on KOReader's socket.http; the
tests pass a fake.

@module ob.github
--]]

local b64 = require("ob/b64")

local M = {}
M.__index = M

local API = "https://api.github.com"

function M.new(opts)
    assert(opts.request, "request function required")
    local self = setmetatable({}, M)
    self.request = opts.request
    self.json = opts.json
    self.owner, self.repo = tostring(opts.owner), tostring(opts.repo)
    self.branch = opts.branch or "main"
    self.token = opts.token
    return self
end

--- "owner/repo" -> owner, repo (nil if malformed).
function M.splitRepo(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^https://github.com/", ""):gsub("%.git$", ""):gsub("/$", "")
    local owner, repo = s:match("^([%w%-_.]+)/([%w%-_.]+)$")
    return owner, repo
end

function M:contentsUrl(path)
    return ("%s/repos/%s/%s/contents/%s?ref=%s"):format(API, self.owner, self.repo, path, self.branch)
end

function M:get(path, raw)
    local headers = {
        ["Accept"] = raw and "application/vnd.github.raw+json" or "application/vnd.github+json",
        ["User-Agent"] = "Onboarder",
        ["X-GitHub-Api-Version"] = "2022-11-28",
    }
    if self.token and self.token ~= "" then
        headers["Authorization"] = "Bearer " .. self.token
    end
    return self.request{ url = self:contentsUrl(path), method = "GET", headers = headers }
end

local function httpError(code, body)
    if code == 401 then return "token rejected (401): check it hasn't expired"
    elseif code == 403 then return "access denied (403): the token needs Contents read and write access to this repo"
    elseif code == 404 then return "not found (404): check the repo name and that the token can see it"
    elseif type(code) ~= "number" then return "network error: " .. tostring(code or body)
    end
    return "GitHub error " .. tostring(code)
end
M.httpError = httpError

--- Directory listing: array of { name, sha, size }. A missing directory is an
--- empty list. Returns nil, err on failure.
function M:listDir(path)
    local code, body = self:get(path)
    if code == 404 then return {} end
    if code ~= 200 then return nil, httpError(code, body) end
    local ok, list = pcall(self.json.decode, body)
    if not ok or type(list) ~= "table" then return nil, "unexpected reply from GitHub" end
    local out = {}
    for _, e in ipairs(list) do
        if type(e) == "table" and e.type == "file" and type(e.name) == "string" then
            out[#out + 1] = { name = e.name, sha = e.sha, size = e.size }
        end
    end
    return out
end

--- A file's contents. Returns nil, err, code on failure (err = "missing" for 404).
function M:readFile(path)
    local code, body = self:get(path, true)
    if code == 200 then return body end
    if code == 404 then return nil, "missing", 404 end
    return nil, httpError(code, body), code
end

function M:readJSON(path)
    local body, err, code = self:readFile(path)
    if not body then return nil, err, code end
    local ok, t = pcall(self.json.decode, body)
    if not ok or type(t) ~= "table" then return nil, "not valid JSON: " .. path end
    return t
end

--- Create a file (or replace one, given its current sha). content is raw bytes.
--- Returns true, or nil, err, code.
function M:put(path, content, message, sha)
    local body = self.json.encode({
        message = message or "Add item",
        content = b64.encode(content),
        branch = self.branch,
        sha = sha,
    })
    local headers = {
        ["Accept"] = "application/vnd.github+json",
        ["User-Agent"] = "Onboarder",
        ["X-GitHub-Api-Version"] = "2022-11-28",
        ["Content-Type"] = "application/json",
        ["Content-Length"] = tostring(#body),
        ["Authorization"] = "Bearer " .. (self.token or ""),
    }
    local url = ("%s/repos/%s/%s/contents/%s"):format(API, self.owner, self.repo, path)
    local code, resp = self.request{ url = url, method = "PUT", headers = headers, body = body }
    if code == 200 or code == 201 then return true end
    if code == 422 then return nil, "GitHub refused the file (422): it may already exist", code end
    return nil, httpError(code, resp), code
end

return M
