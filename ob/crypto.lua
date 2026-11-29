--[[--
AES-256-GCM, PBKDF2-HMAC-SHA256 and random bytes, through the libcrypto that
KOReader already ships (LibreSSL on Kindle). Nothing is bundled.

Matches what the Chrome extension does with WebCrypto: the ciphertext is
followed by the 16-byte GCM tag, IVs are 12 bytes.

@module ob.crypto
--]]

local ffi = require("ffi")

-- Declared one at a time: KOReader's own ffi/crypto_h declares some of these
-- too, and LuaJIT refuses to redeclare, which would skip the rest of a block.
local DECLS = {
    "typedef struct engine_st ENGINE;",
    "typedef struct evp_cipher_st EVP_CIPHER;",
    "typedef struct evp_cipher_ctx_st EVP_CIPHER_CTX;",
    "typedef struct evp_md_st EVP_MD;",
    "EVP_CIPHER_CTX *EVP_CIPHER_CTX_new(void);",
    "void EVP_CIPHER_CTX_free(EVP_CIPHER_CTX *);",
    "int EVP_CIPHER_CTX_ctrl(EVP_CIPHER_CTX *, int, int, void *);",
    "const EVP_CIPHER *EVP_aes_256_gcm(void);",
    "int EVP_EncryptInit_ex(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *);",
    "int EVP_EncryptUpdate(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);",
    "int EVP_EncryptFinal_ex(EVP_CIPHER_CTX *, unsigned char *, int *);",
    "int EVP_DecryptInit_ex(EVP_CIPHER_CTX *, const EVP_CIPHER *, ENGINE *, const unsigned char *, const unsigned char *);",
    "int EVP_DecryptUpdate(EVP_CIPHER_CTX *, unsigned char *, int *, const unsigned char *, int);",
    "int EVP_DecryptFinal_ex(EVP_CIPHER_CTX *, unsigned char *, int *);",
    "const EVP_MD *EVP_sha256(void);",
    "int PKCS5_PBKDF2_HMAC(const char *, int, const unsigned char *, int, int, const EVP_MD *, int, unsigned char *);",
    "int RAND_bytes(unsigned char *, int);",
}
for _, decl in ipairs(DECLS) do pcall(ffi.cdef, decl) end

local EVP_CTRL_GCM_SET_IVLEN = 0x9
local EVP_CTRL_GCM_GET_TAG = 0x10
local EVP_CTRL_GCM_SET_TAG = 0x11

local IV_LEN = 12
local TAG_LEN = 16
local KEY_LEN = 32

local lib
local function libcrypto()
    if lib then return lib end
    -- KOReader: ffi.loadlib knows where its libs live ("57" is LibreSSL's soname).
    if ffi.loadlib then
        local ok, l = pcall(ffi.loadlib, "crypto", "57")
        if ok and l then lib = l; return lib end
    end
    -- Older KOReader builds, then the desktop (for the tests).
    for _, name in ipairs{ "libs/libcrypto.so.57", "libs/libcrypto.so.1.1", "libs/libcrypto.so",
                           "libcrypto.so.3", "libcrypto.so.1.1", "crypto" } do
        local ok, l = pcall(ffi.load, name)
        if ok and l then lib = l; return lib end
    end
    error("Onboarder: couldn't load libcrypto")
end

local M = { IV_LEN = IV_LEN, TAG_LEN = TAG_LEN, KEY_LEN = KEY_LEN }

--- Random bytes from libcrypto, or /dev/urandom if that fails.
function M.randomBytes(n)
    local buf = ffi.new("unsigned char[?]", n)
    local ok, res = pcall(function() return libcrypto().RAND_bytes(buf, n) end)
    if ok and res == 1 then return ffi.string(buf, n) end
    local f = assert(io.open("/dev/urandom", "rb"))
    local s = f:read(n)
    f:close()
    assert(s and #s == n, "not enough random bytes")
    return s
end

function M.pbkdf2(pass, salt, iterations, key_len)
    key_len = key_len or KEY_LEN
    local C = libcrypto()
    local out = ffi.new("unsigned char[?]", key_len)
    local res = C.PKCS5_PBKDF2_HMAC(pass, #pass, salt, #salt, iterations, C.EVP_sha256(), key_len, out)
    assert(res == 1, "PBKDF2 failed")
    return ffi.string(out, key_len)
end

local function withContext(fn)
    local C = libcrypto()
    local ctx = C.EVP_CIPHER_CTX_new()
    assert(ctx ~= nil, "EVP_CIPHER_CTX_new failed")
    local ok, a, b = pcall(fn, C, ctx)
    C.EVP_CIPHER_CTX_free(ctx)
    if not ok then error(a, 0) end
    return a, b
end

--- Encrypt; returns ciphertext .. tag.
function M.gcmEncrypt(key, iv, plaintext, aad)
    assert(#key == KEY_LEN and #iv == IV_LEN, "bad key or IV length")
    return withContext(function(C, ctx)
        local outl = ffi.new("int[1]")
        assert(C.EVP_EncryptInit_ex(ctx, C.EVP_aes_256_gcm(), nil, nil, nil) == 1)
        assert(C.EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, IV_LEN, nil) == 1)
        assert(C.EVP_EncryptInit_ex(ctx, nil, nil, key, iv) == 1)
        if aad and #aad > 0 then
            assert(C.EVP_EncryptUpdate(ctx, nil, outl, aad, #aad) == 1)
        end
        local out = ffi.new("unsigned char[?]", #plaintext + 16)
        assert(C.EVP_EncryptUpdate(ctx, out, outl, plaintext, #plaintext) == 1)
        local n = outl[0]
        assert(C.EVP_EncryptFinal_ex(ctx, out + n, outl) == 1)
        n = n + outl[0]
        local tag = ffi.new("unsigned char[?]", TAG_LEN)
        assert(C.EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, TAG_LEN, tag) == 1)
        return ffi.string(out, n) .. ffi.string(tag, TAG_LEN)
    end)
end

--- Decrypt ciphertext .. tag; returns the plaintext, or nil if the key is
--- wrong or the data was changed.
function M.gcmDecrypt(key, iv, data, aad)
    if #key ~= KEY_LEN or #iv ~= IV_LEN or #data < TAG_LEN then return nil end
    local ct = data:sub(1, #data - TAG_LEN)
    local tag = data:sub(#data - TAG_LEN + 1)
    local ok, res = pcall(withContext, function(C, ctx)
        local outl = ffi.new("int[1]")
        if C.EVP_DecryptInit_ex(ctx, C.EVP_aes_256_gcm(), nil, nil, nil) ~= 1 then return nil end
        if C.EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, IV_LEN, nil) ~= 1 then return nil end
        if C.EVP_DecryptInit_ex(ctx, nil, nil, key, iv) ~= 1 then return nil end
        if aad and #aad > 0 then
            if C.EVP_DecryptUpdate(ctx, nil, outl, aad, #aad) ~= 1 then return nil end
        end
        local out = ffi.new("unsigned char[?]", #ct + 16)
        if C.EVP_DecryptUpdate(ctx, out, outl, ct, #ct) ~= 1 then return nil end
        local n = outl[0]
        local tagbuf = ffi.new("unsigned char[?]", TAG_LEN)
        ffi.copy(tagbuf, tag, TAG_LEN)
        if C.EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, TAG_LEN, tagbuf) ~= 1 then return nil end
        if C.EVP_DecryptFinal_ex(ctx, out + n, outl) ~= 1 then return nil end
        n = n + outl[0]
        return ffi.string(out, n)
    end)
    if ok then return res end
    return nil
end

return M
