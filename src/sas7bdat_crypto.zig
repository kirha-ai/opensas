//! AES and AES2 primitives for encrypted `.sas7bdat` files.
//!
//! This module implements the following steps.
//!   * the ENCRYPTKEY is NUL-padded to 64 bytes;
//!   * K0 = PBKDF2-HMAC-SHA1(P, salt="", 1200, 64);
//!   * B  = AES-256-CBC(K0[0:32], default IV, P) — the encoded password;
//!   * AES  page key = PBKDF2-HMAC-SHA1(B, big-endian floor(creation seconds), 1200, 32),
//!     page IV = the fixed default IV;
//!   * AES2 page key = PBKDF2-HMAC-SHA256(B, field[16:32], 10000, 32),
//!     page IV = field[0:16];
//!   * each page is AES-256-CBC with no padding, resetting the IV per page.
//!
//! The format has no separate key-verifier or MAC. A wrong key is detected by
//! validating the decrypted page structure (page type/counts/page number), so
//! callers must not expose decoded rows before those checks pass.

const std = @import("std");

const HmacSha1 = std.crypto.auth.hmac.HmacSha1;
const HmacSha256 = std.crypto.auth.hmac.sha2.HmacSha256;
const Aes256 = std.crypto.core.aes.Aes256;

pub const Encryption = enum { none, aes, aes2 };

pub const Error = error{
    InvalidKey,
    InvalidLength,
    InvalidTimestamp,
    DerivationFailed,
};

/// Default IV used by the password-encoding cipher and by the legacy AES page
/// cipher. The provider supplies this when the caller does not pass an IV.
pub const default_iv: [16]u8 = .{
    0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08,
    0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10,
};

/// Request-scoped ENCRYPTKEY value. The buffer is fixed-size and must be
/// wiped with `deinit`; callers should not duplicate this value casually.
pub const Credential = struct {
    bytes: [64]u8 = [_]u8{0} ** 64,
    len: u8 = 0,

    pub fn init(key: []const u8) Error!Credential {
        if (key.len == 0 or key.len > 64) return error.InvalidKey;
        var c = Credential{};
        @memcpy(c.bytes[0..key.len], key);
        c.len = @intCast(key.len);
        return c;
    }

    pub fn deinit(self: *Credential) void {
        wipe(&self.bytes);
        self.len = 0;
    }

    pub fn slice(self: *const Credential) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const PageKey = struct {
    key: [32]u8 = undefined,
    iv: [16]u8 = undefined,
};

/// Zero a byte buffer in a way the optimizer cannot discard.
pub fn wipe(buf: []u8) void {
    std.crypto.secureZero(u8, @volatileCast(buf));
}

fn wipeContext(ctx: anytype) void {
    wipe(std.mem.asBytes(ctx));
}

/// Derive the 64-byte encoded password B from the user key.
pub fn deriveEncodedPassword(key: []const u8, out: *[64]u8) Error!void {
    if (key.len == 0 or key.len > 64) return error.InvalidKey;
    var padded = [_]u8{0} ** 64;
    @memcpy(padded[0..key.len], key);

    var k0: [64]u8 = undefined;
    defer wipe(&k0);
    std.crypto.pwhash.pbkdf2(&k0, &padded, "", 1200, HmacSha1) catch return error.DerivationFailed;

    aes256CbcEncrypt(k0[0..32].*, default_iv, out, &padded) catch return error.DerivationFailed;
    wipe(&padded);
}

/// The legacy AES salt is the creation timestamp truncated to whole SAS
/// seconds and stored as a big-endian 64-bit integer.
pub fn timestampSalt(creation_time: f64, out: *[8]u8) Error!void {
    if (!std.math.isFinite(creation_time)) return error.InvalidTimestamp;
    const whole = @floor(creation_time);
    if (whole < @as(f64, @floatFromInt(std.math.minInt(i64))) or
        whole > @as(f64, @floatFromInt(std.math.maxInt(i64))))
    {
        return error.InvalidTimestamp;
    }
    const secs: i64 = @intFromFloat(whole);
    std.mem.writeInt(i64, out, secs, .big);
}

/// Derive a page key and IV. `aes2_field` is the 32-byte encrypted header
/// field for AES2 (IV first, salt second) and is ignored for legacy AES.
pub fn derivePageKey(
    algorithm: Encryption,
    key: []const u8,
    creation_time: f64,
    aes2_field: []const u8,
    out: *PageKey,
) Error!void {
    var encoded: [64]u8 = undefined;
    defer wipe(&encoded);
    try deriveEncodedPassword(key, &encoded);

    switch (algorithm) {
        .none => return error.InvalidKey,
        .aes => {
            var salt: [8]u8 = undefined;
            defer wipe(&salt);
            try timestampSalt(creation_time, &salt);
            std.crypto.pwhash.pbkdf2(&out.key, &encoded, &salt, 1200, HmacSha1) catch return error.DerivationFailed;
            out.iv = default_iv;
        },
        .aes2 => {
            if (aes2_field.len != 32) return error.InvalidLength;
            std.crypto.pwhash.pbkdf2(&out.key, &encoded, aes2_field[16..32], 10000, HmacSha256) catch return error.DerivationFailed;
            @memcpy(&out.iv, aes2_field[0..16]);
        },
    }
}

/// In-place AES-256-CBC, no padding.
pub fn aes256CbcEncrypt(key: [32]u8, iv: [16]u8, dst: []u8, src: []const u8) Error!void {
    if (src.len != dst.len or src.len % 16 != 0) return error.InvalidLength;
    var ctx = Aes256.initEnc(key);
    defer wipeContext(&ctx);
    var prev = iv;
    defer wipe(&prev);
    var i: usize = 0;
    while (i < src.len) : (i += 16) {
        var in_block: [16]u8 = undefined;
        for (0..16) |j| in_block[j] = src[i + j] ^ prev[j];
        var out_block: [16]u8 = undefined;
        ctx.encrypt(out_block[0..], in_block[0..]);
        @memcpy(dst[i .. i + 16], &out_block);
        prev = out_block;
    }
}

/// In-place AES-256-CBC decrypt, no padding.
pub fn aes256CbcDecrypt(key: [32]u8, iv: [16]u8, dst: []u8, src: []const u8) Error!void {
    if (src.len != dst.len or src.len % 16 != 0) return error.InvalidLength;
    var ctx = Aes256.initDec(key);
    defer wipeContext(&ctx);
    var prev = iv;
    defer wipe(&prev);
    var i: usize = 0;
    while (i < src.len) : (i += 16) {
        var cipher_block: [16]u8 = undefined;
        @memcpy(&cipher_block, src[i .. i + 16]);
        var dec_block: [16]u8 = undefined;
        ctx.decrypt(dec_block[0..], cipher_block[0..]);
        for (0..16) |j| dst[i + j] = dec_block[j] ^ prev[j];
        prev = cipher_block;
    }
}

test "AES-256-CBC NIST SP 800-38A, two blocks" {
    var key: [32]u8 = undefined;
    var iv: [16]u8 = undefined;
    _ = try std.fmt.hexToBytes(&key, "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4");
    _ = try std.fmt.hexToBytes(&iv, "000102030405060708090a0b0c0d0e0f");
    const plain = [_]u8{
        0x6b, 0xc1, 0xbe, 0xe2, 0x2e, 0x40, 0x9f, 0x96, 0xe9, 0x3d, 0x7e, 0x11, 0x73, 0x93, 0x17, 0x2a,
        0xae, 0x2d, 0x8a, 0x57, 0x1e, 0x03, 0xac, 0x9c, 0x9e, 0xb7, 0x6f, 0xac, 0x45, 0xaf, 0x8e, 0x51,
    };
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d");

    var buf = plain;
    try aes256CbcEncrypt(key, iv, &buf, &plain);
    try std.testing.expectEqualSlices(u8, &expected, &buf);

    var back = buf;
    try aes256CbcDecrypt(key, iv, &back, &buf);
    try std.testing.expectEqualSlices(u8, &plain, &back);
}

test "DemoKey42 encoded-password vector" {
    var got: [64]u8 = undefined;
    try deriveEncodedPassword("DemoKey42", &got);
    var expected: [64]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "04ef7f3115ba4055fa81056d9e73c78b9db62c1af03afab9e34fd07d69c0504b49a7d271abd004eee2d1a7d3dcdb2938e4ad88a173ec97093b5b9add5139529f");
    try std.testing.expectEqualSlices(u8, &expected, &got);
}

test "legacy AES page key from the creation timestamp" {
    var pk: PageKey = undefined;
    try derivePageKey(.aes, "DemoKey42", 2113284372.770691, &.{}, &pk);
    var expected_key: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected_key, "1f51031000732ca7cbb98f774a75c107e8afb2db4afb8ba4a24c3c81e6eb5013");
    var expected_iv: [16]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected_iv, "0102030405060708090a0b0c0d0e0f10");
    try std.testing.expectEqualSlices(u8, &expected_key, &pk.key);
    try std.testing.expectEqualSlices(u8, &expected_iv, &pk.iv);
    wipe(&pk.key);
}

test "AES2 page key and IV from the 32-byte header field" {
    var field: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&field, "ef40698503207bac1d9026252b3dc2176e3c5b5c7e25b4b2dbffc783c335ed78");
    var pk: PageKey = undefined;
    try derivePageKey(.aes2, "DemoKey42", 0.0, &field, &pk);
    var expected_key: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected_key, "fe1a3bcfdbd2d4bd4b7c1b28a2081b109f391912d2fb96e9a605e4b56694b64d");
    var expected_iv: [16]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected_iv, "ef40698503207bac1d9026252b3dc217");
    try std.testing.expectEqualSlices(u8, &expected_key, &pk.key);
    try std.testing.expectEqualSlices(u8, &expected_iv, &pk.iv);
    wipe(&pk.key);
}

test "credential rejects empty and over-length keys" {
    try std.testing.expectError(error.InvalidKey, Credential.init(""));
    try std.testing.expectError(error.InvalidKey, Credential.init(&([_]u8{'x'} ** 65)));
    var c = try Credential.init("DemoKey42");
    try std.testing.expectEqualStrings("DemoKey42", c.slice());
    c.deinit();
    try std.testing.expectEqual(@as(u8, 0), c.len);
}
