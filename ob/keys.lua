--[[--
The encrypted formats, shared with the Chrome extension (see docs/FORMAT.md).

  envelope  { v = 1, iv = <b64 12 bytes>, ct = <b64 ciphertext..tag> }
  keyinfo   { format = "onboarder", v = 1, kdf = "pbkdf2-sha256",
              iterations = n, salt = <b64>, check = <envelope> }
  pin wrap  { v = 1, iterations = n, salt = <b64>, key = <envelope> }

The master key comes from the passphrase and keyinfo. On the Kindle it's kept
only wrapped with a key derived from the PIN, so the passphrase is typed once.

@module ob.keys
--]]

local b64 = require("ob/b64")
local crypto = require("ob/crypto")

local M = {
    AAD_ITEM = "onboarder/v1/item",
    AAD_CHECK = "onboarder/v1/check",
    AAD_PIN = "onboarder/v1/pin",
    CHECK_TEXT = "onboarder key check",
    FORMAT = "onboarder",
    KDF_ITERATIONS = 600000,
    PIN_ITERATIONS = 100000,
    PIN_LENGTH = 6,
}

function M.seal(key, plaintext, aad)
    local iv = crypto.randomBytes(crypto.IV_LEN)
    return { v = 1, iv = b64.encode(iv), ct = b64.encode(crypto.gcmEncrypt(key, iv, plaintext, aad)) }
end

--- Returns the plaintext, or nil if the key is wrong or the envelope is damaged.
function M.open(key, env, aad)
    if type(env) ~= "table" or env.v ~= 1 then return nil end
    local iv, ct = b64.decode(env.iv), b64.decode(env.ct)
    if not (iv and ct) then return nil end
    return crypto.gcmDecrypt(key, iv, ct, aad)
end

function M.isEnvelope(t)
    return type(t) == "table" and t.v == 1 and type(t.iv) == "string" and type(t.ct) == "string"
end

function M.isKeyInfo(t)
    return type(t) == "table" and t.format == M.FORMAT and t.v == 1 and t.kdf == "pbkdf2-sha256"
        and type(t.iterations) == "number" and t.iterations >= 1000
        and type(t.salt) == "string" and M.isEnvelope(t.check)
end

--- Derive the master key from the passphrase. Returns the key, or nil and a
--- reason ("format" or "passphrase").
function M.masterKey(passphrase, keyinfo)
    if not M.isKeyInfo(keyinfo) then return nil, "format" end
    local salt = b64.decode(keyinfo.salt)
    if not salt then return nil, "format" end
    local key = crypto.pbkdf2(passphrase, salt, keyinfo.iterations, crypto.KEY_LEN)
    if M.open(key, keyinfo.check, M.AAD_CHECK) ~= M.CHECK_TEXT then
        return nil, "passphrase"
    end
    return key
end

--- Make a new keyinfo for a repo that doesn't have one yet (added for
--- Onboarder; the Chrome extension's createKeyInfo does the same).
--- Returns keyinfo, master key. Takes a few seconds on a Kindle.
function M.createKeyInfo(passphrase, iterations)
    iterations = iterations or M.KDF_ITERATIONS
    local salt = crypto.randomBytes(16)
    local key = crypto.pbkdf2(passphrase, salt, iterations, crypto.KEY_LEN)
    return {
        format = M.FORMAT, v = 1, kdf = "pbkdf2-sha256", iterations = iterations,
        salt = b64.encode(salt), check = M.seal(key, M.CHECK_TEXT, M.AAD_CHECK),
    }, key
end

function M.wrapWithPin(master, pin, iterations)
    iterations = iterations or M.PIN_ITERATIONS
    local salt = crypto.randomBytes(16)
    local pin_key = crypto.pbkdf2(pin, salt, iterations, crypto.KEY_LEN)
    return { v = 1, iterations = iterations, salt = b64.encode(salt), key = M.seal(pin_key, master, M.AAD_PIN) }
end

--- Returns the master key, or nil if the PIN is wrong.
function M.unwrapWithPin(wrapped, pin)
    if type(wrapped) ~= "table" or wrapped.v ~= 1 or type(wrapped.iterations) ~= "number" then return nil end
    local salt = b64.decode(wrapped.salt)
    if not salt then return nil end
    local pin_key = crypto.pbkdf2(pin, salt, wrapped.iterations, crypto.KEY_LEN)
    local master = M.open(pin_key, wrapped.key, M.AAD_PIN)
    if master and #master == crypto.KEY_LEN then return master end
    return nil
end

function M.isValidPin(pin)
    return type(pin) == "string" and #pin == M.PIN_LENGTH and pin:match("^%d+$") ~= nil
end

return M
