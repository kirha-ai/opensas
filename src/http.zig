//! PROC HTTP transport (FEAT-prochttp, GH#138, D-039): one request out, one
//! COMPLETE response back. Parsing the step and reporting to the SAS log stay
//! in main.zig; this file only talks HTTP, through `std.http.Client` (TLS and
//! the system CA bundle come with it — no third-party dependency).
//!
//! What the wire looks like was read off real SAS 9.4 M9 with an echo service
//! (2026-12-31 runs, quoted at each site below):
//!   - request headers SAS sends by itself: `Accept: */*`, `Host`,
//!     `User-Agent: SAS/9`; a POST adds `Content-Length` and, unless a HEADERS
//!     statement names one, `Content-Type: application/x-www-form-urlencoded`
//!     (also with NO body: `Content-Length: 0`);
//!   - NO `Accept-Encoding`, and a response that is gzip-encoded anyway is
//!     written to OUT= as the raw gzip bytes (163 bytes, `1F 8B 08 …`) — so
//!     the body here is never decoded either;
//!   - a GET follows a 302 and reports the final 200; a POST does not: it
//!     reports the 302 itself, with an empty body.
//!
//! ponytail: the whole body is held in memory before anything is written
//! (that is the requirement — no partial OUT= file); a multi-gigabyte download
//! needs a spool file. ponytail: one connection per request, closed after it —
//! no connection or cookie cache, so the SAS options that tune those caches
//! are named gaps in main.zig rather than silent no-ops.
//! ponytail: no time-out (SAS's default is none too; TIMEOUT= is a named gap).

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// wasm32-wasi has no sockets: nothing below `perform`'s first line is
/// compiled there (`zig build wasm`), and PROC HTTP is a loud ERROR.
pub const supported = !builtin.target.cpu.arch.isWasm() and builtin.target.os.tag != .wasi;

pub const Method = enum { GET, POST };

pub const Header = struct { name: []const u8, value: []const u8 };

pub const Request = struct {
    method: Method,
    /// Absolute `http://` or `https://` URL, already URL-encoded (Procedures
    /// Guide, URL=: "The URL that is passed to PROC HTTP is assumed to be URL
    /// encoded").
    url: []const u8,
    headers: []const Header = &.{},
    /// Sent only with POST. SAS 9.4 M9 drops IN= on a GET (verified: an echo
    /// service saw no body and no Content-Length), and so does `perform`.
    body: ?[]const u8 = null,
};

pub const FailureKind = enum {
    /// This build has no sockets (wasm).
    no_sockets,
    /// The URL does not parse, or names no host.
    bad_url,
    /// Neither `http` nor `https`.
    bad_scheme,
    /// The host name did not resolve.
    resolve,
    /// The host answered "connection refused".
    refused,
    /// Any other failure to open the connection.
    connect,
    /// TLS: the handshake, the certificate chain or the CA bundle.
    tls,
    /// More redirects than SAS follows (MAXREDIRECTS= default 5).
    redirects,
    /// The response ended before its declared length: a cut-off download.
    truncated,
    /// Anything else (a malformed response, a write error…).
    protocol,
};

pub const Failure = struct {
    kind: FailureKind,
    /// The Zig error behind it, for the log line (never a header or a body).
    cause: []const u8 = "",
    host: []const u8 = "",
    port: u16 = 0,
};

pub const Response = struct {
    status: u16,
    /// The complete body, exactly as received (never decoded).
    body: []const u8,
};

pub const Outcome = union(enum) {
    response: Response,
    failure: Failure,
};

/// SAS follows at most 5 redirects (Procedures Guide, MAXREDIRECTS=: "Default 5").
const max_redirects = 5;

/// Send `req` and return the whole response, or why there is none. Never a
/// partial body: any read that ends early is a `failure`.
pub fn perform(a: std.mem.Allocator, io: Io, req: Request) error{OutOfMemory}!Outcome {
    if (comptime !supported) return .{ .failure = .{ .kind = .no_sockets } };
    return performNative(a, io, req);
}

fn performNative(a: std.mem.Allocator, io: Io, req: Request) error{OutOfMemory}!Outcome {
    var uri = std.Uri.parse(req.url) catch |e| return fail(.bad_url, e);

    // The standard headers std.http writes itself take a HEADERS value through
    // their own slot (a second copy in `extra_headers` would send the header
    // twice); everything else rides along as given.
    var std_headers: std.http.Client.Request.Headers = .{
        .user_agent = .{ .override = "opensas" }, // SAS sends `SAS/9`; we say who we are
        .accept_encoding = .omit, // SAS sends none (see the file header)
        // SAS's default for POST (Procedures Guide Table 35.1, and the echo runs).
        .content_type = if (req.method == .POST) .{ .override = "application/x-www-form-urlencoded" } else .default,
        // A `user:password@` in the URL would otherwise become a Basic
        // Authorization header by default; main.zig refuses such a URL (a
        // named gap), and this keeps the transport from inventing credentials.
        .authorization = .omit,
    };
    var plain: std.ArrayList(std.http.Header) = .empty;
    var with_credentials: std.ArrayList(std.http.Header) = .empty;
    var has_accept = false;
    for (req.headers) |h| {
        const eq = std.ascii.eqlIgnoreCase;
        if (eq(h.name, "host")) {
            std_headers.host = .{ .override = h.value };
        } else if (eq(h.name, "user-agent")) {
            std_headers.user_agent = .{ .override = h.value };
        } else if (eq(h.name, "connection")) {
            std_headers.connection = .{ .override = h.value };
        } else if (eq(h.name, "accept-encoding")) {
            std_headers.accept_encoding = .{ .override = h.value };
        } else if (eq(h.name, "content-type")) {
            std_headers.content_type = .{ .override = h.value };
        } else if (eq(h.name, "content-length") or eq(h.name, "transfer-encoding")) {
            // Ours to compute from the body; a second one would corrupt the framing.
            return fail(.protocol, error.HeaderOwnedByTransport);
        } else {
            if (eq(h.name, "accept")) has_accept = true;
            const header: std.http.Header = .{ .name = h.name, .value = h.value };
            try with_credentials.append(a, header);
            if (!isCredential(h.name)) try plain.append(a, header);
        }
    }
    if (!has_accept) {
        try plain.append(a, .{ .name = "Accept", .value = "*/*" });
        try with_credentials.append(a, .{ .name = "Accept", .value = "*/*" });
    }

    // The client's allocator "must be thread-safe" (std.http.Client) and the
    // run arena is not; `deinit` gives everything back. The body goes to `a`.
    var client: std.http.Client = .{ .allocator = std.heap.smp_allocator, .io = io };
    defer client.deinit();

    // Redirects are followed HERE, one request per hop, not by std.http: its
    // `privileged_headers` (the list it drops when a redirect leaves the
    // domain) is never written to the wire in Zig 0.16, so the only way to
    // send a credential to the first host and not to the next is to do the
    // hops ourselves.
    var credentials = true;
    var hops: usize = 0;
    while (true) {
        const tls = if (std.ascii.eqlIgnoreCase(uri.scheme, "http")) false else if (std.ascii.eqlIgnoreCase(uri.scheme, "https")) true else return fail(.bad_scheme, error.UnsupportedUriScheme);
        var host_buf: [Io.net.HostName.max_len]u8 = undefined;
        const host_name = uri.getHost(&host_buf) catch |e| return fail(.bad_url, e);
        const host = try a.dupe(u8, host_name.bytes);
        const port: u16 = uri.port orelse if (tls) 443 else 80;

        var request = client.request(switch (req.method) {
            .GET => .GET,
            .POST => .POST,
        }, uri, .{
            .keep_alive = false,
            .redirect_behavior = .unhandled,
            .headers = std_headers,
            .extra_headers = if (credentials) with_credentials.items else plain.items,
        }) catch |e| return failConnect(e, host, port);
        defer request.deinit();
        // The body is stored as received, so any Content-Encoding is acceptable.
        request.accept_encoding = @splat(true);

        switch (req.method) {
            .GET => request.sendBodiless() catch |e| return fail(.protocol, e),
            .POST => {
                const payload = req.body orelse "";
                request.transfer_encoding = .{ .content_length = payload.len };
                var body = request.sendBodyUnflushed(&.{}) catch |e| return fail(.protocol, e);
                body.writer.writeAll(payload) catch |e| return fail(.protocol, e);
                body.end() catch |e| return fail(.protocol, e);
                request.connection.?.flush() catch |e| return fail(.protocol, e);
            },
        }

        var response = request.receiveHead(&.{}) catch |e| return failConnect(e, host, port);
        const status: u16 = @intFromEnum(response.head.status);

        // GET follows a redirect, POST reports the 3xx itself (SAS 9.4 M9, see
        // the file header; FOLLOWLOC "is the default behavior for the GET
        // method", NOFOLLOWLOC "for HTTP methods that write data").
        if (req.method == .GET) switch (status) {
            301, 302, 303, 307, 308 => if (response.head.location) |location| {
                if (hops == max_redirects) return fail(.redirects, error.TooManyHttpRedirects);
                hops += 1;
                // The buffer must outlive this hop: `uri` points into it.
                // Room for the Location itself and, when it is relative, for
                // its merge with the current path (`resolveInPlace`).
                const path_len = switch (uri.path) {
                    .raw, .percent_encoded => |p| p.len,
                };
                var buf = try a.alloc(u8, 2 * location.len + path_len + 16);
                @memcpy(buf[0..location.len], location);
                const next = uri.resolveInPlace(location.len, &buf) catch |e| return fail(.bad_url, e);
                // A credential goes only to the host it was written for, over
                // a scheme at least as safe: once the chain leaves, it stays off.
                var next_buf: [Io.net.HostName.max_len]u8 = undefined;
                const next_host = next.getHost(&next_buf) catch |e| return fail(.bad_url, e);
                if (!std.ascii.eqlIgnoreCase(next_host.bytes, host) or !std.ascii.eqlIgnoreCase(next.scheme, uri.scheme)) credentials = false;
                uri = next;
                continue;
            },
            else => {},
        };

        // Copied out now: `reader` invalidates the head.
        const declared: ?u64 = if (response.head.transfer_encoding == .none) response.head.content_length else null;
        var sink: Io.Writer.Allocating = .init(a);
        var transfer_buf: [4096]u8 = undefined;
        const reader = response.reader(&transfer_buf);
        _ = reader.streamRemaining(&sink.writer) catch |e| switch (e) {
            error.WriteFailed => return error.OutOfMemory,
            // A chunked body that stops mid-chunk, a reset connection, a TLS
            // stream closed without its close_notify: all a cut-off download.
            error.ReadFailed => return fail(.truncated, if (response.bodyErr()) |be| be else error.ReadFailed),
        };
        const body = sink.written();
        // A Content-Length body is read to exactly its length or not at all —
        // but do not lean on that: fewer bytes than declared is a cut-off download.
        if (declared) |n| if (body.len != n) return fail(.truncated, error.EndOfStream);
        return .{ .response = .{ .status = status, .body = body } };
    }
}

/// Headers that carry a secret: never sent on to another host by a redirect.
fn isCredential(name: []const u8) bool {
    inline for (.{ "authorization", "cookie", "proxy-authorization" }) |c|
        if (std.ascii.eqlIgnoreCase(name, c)) return true;
    return false;
}

fn fail(kind: FailureKind, e: anyerror) Outcome {
    return .{ .failure = .{ .kind = kind, .cause = @errorName(e) } };
}

/// Sort a connect-phase error (also raised while following a redirect) into
/// the classes main.zig words differently.
fn failConnect(e: anyerror, host: []const u8, port: u16) Outcome {
    const kind: FailureKind = switch (e) {
        error.UnknownHostName,
        error.NameServerFailure,
        error.NoAddressReturned,
        error.ResolvConfParseFailed,
        error.InvalidDnsARecord,
        error.InvalidDnsAAAARecord,
        error.InvalidDnsCnameRecord,
        error.DetectingNetworkConfigurationFailed,
        => .resolve,
        error.ConnectionRefused => .refused,
        error.TlsInitializationFailed, error.CertificateBundleLoadFailure => .tls,
        error.TooManyHttpRedirects => .redirects,
        error.UnsupportedUriScheme => .bad_scheme,
        error.UriMissingHost, error.HttpRedirectLocationInvalid, error.HttpRedirectLocationMissing, error.HttpRedirectLocationOversize => .bad_url,
        error.HttpChunkTruncated, error.HttpRequestTruncated, error.HttpConnectionClosing => .truncated,
        error.AddressUnavailable,
        error.AddressFamilyUnsupported,
        error.ConnectionPending,
        error.ConnectionResetByPeer,
        error.HostUnreachable,
        error.NetworkUnreachable,
        error.NetworkDown,
        error.Timeout,
        error.AccessDenied,
        => .connect,
        else => .protocol,
    };
    return .{ .failure = .{ .kind = kind, .cause = @errorName(e), .host = host, .port = port } };
}

/// The phrase SAS 9.4 puts in SYS_PROCHTTP_STATUS_PHRASE and in its
/// `NOTE: <code> <phrase>` line. It is SAS's OWN table, not the server's
/// reason phrase: a server that answered `302 Found` was reported as
/// `302 Moved Temporarily`, `504 Gateway Timeout` as `Gateway Time-out`, and
/// 299/307/308/416/417/418/429 came back with an EMPTY phrase (SAS 9.4 M9,
/// 2026-12-31, one request per code below against a status-echo service).
/// 404 and 500 are from the GH#138 runs. The wording is RFC 2068 plus the
/// WebDAV codes of RFC 2518.
/// ponytail: 100, 101, 102, 207, 300, 304, 305, 407 and 408 were not run
/// (a 1xx/304 answer or a proxy challenge does not come back from an echo
/// service as a plain response); they take the name the same two RFCs give
/// them. Every other code is empty, as the unknown codes above were.
pub fn sasPhrase(status: u16) []const u8 {
    return switch (status) {
        100 => "Continue", // unverified, RFC 2068
        101 => "Switching Protocols", // unverified, RFC 2068
        102 => "Processing", // unverified, RFC 2518
        200 => "OK",
        201 => "Created",
        202 => "Accepted",
        203 => "Non-Authoritative Information",
        204 => "No Content",
        205 => "Reset Content",
        206 => "Partial Content",
        207 => "Multi-Status", // unverified, RFC 2518
        300 => "Multiple Choices", // unverified, RFC 2068
        301 => "Moved Permanently",
        302 => "Moved Temporarily",
        303 => "See Other",
        304 => "Not Modified", // unverified, RFC 2068
        305 => "Use Proxy", // unverified, RFC 2068
        400 => "Bad Request",
        401 => "Unauthorized",
        402 => "Payment Required",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        406 => "Not Acceptable",
        407 => "Proxy Authentication Required", // unverified, RFC 2068
        408 => "Request Time-out", // unverified, RFC 2068
        409 => "Conflict",
        410 => "Gone",
        411 => "Length Required",
        412 => "Precondition Failed",
        413 => "Request Entity Too Large",
        414 => "Request-URI Too Large",
        415 => "Unsupported Media Type",
        422 => "Unprocessable Entity",
        423 => "Locked",
        424 => "Failed Dependency",
        500 => "Internal Server Error",
        501 => "Not Implemented",
        502 => "Bad Gateway",
        503 => "Service Unavailable",
        504 => "Gateway Time-out",
        505 => "HTTP Version not supported",
        507 => "Insufficient Storage",
        else => "",
    };
}

// ── tests: a canned server on 127.0.0.1, never the internet ────────────────

/// A one-thread HTTP/1.1 server on an ephemeral loopback port, for the tests
/// here and in main.zig. Every route answers from a fixed script and closes
/// the connection; the last request it saw is kept for assertions.
pub const TestServer = if (builtin.is_test) struct {
    io: Io,
    server: Io.net.Server,
    port: u16,
    thread: std.Thread = undefined,
    stop: std.atomic.Value(bool) = .init(false),
    /// The last request, head and body, as received.
    seen_buf: [4096]u8 = undefined,
    seen_len: usize = 0,
    hits: std.atomic.Value(u32) = .init(0),

    pub const body_ok = "date,rate\n2026-01-01,1.25\n2026-01-02,1.26\n";
    pub const body_missing = "Series NOPE not found.\n";
    /// Not valid gzip beyond its magic number: the client must not decode it.
    pub const body_gzip = "\x1f\x8b\x08\x00not-really-gzip";

    pub fn start(self: *@This(), io: Io) !void {
        const address = try Io.net.IpAddress.parseIp4("127.0.0.1", 0);
        self.* = .{ .io = io, .server = try address.listen(io, .{ .reuse_address = true }), .port = undefined };
        self.port = self.server.socket.address.getPort();
        self.thread = try std.Thread.spawn(.{}, serve, .{self});
    }

    pub fn deinit(self: *@This()) void {
        self.stop.store(true, .release);
        // Unblock the accept with one last connection.
        const address = Io.net.IpAddress.parseIp4("127.0.0.1", self.port) catch unreachable;
        if (address.connect(self.io, .{ .mode = .stream })) |s| s.close(self.io) else |_| {}
        self.thread.join();
        self.server.deinit(self.io);
    }

    pub fn url(self: *const @This(), a: std.mem.Allocator, path: []const u8) ![]const u8 {
        return std.fmt.allocPrint(a, "http://127.0.0.1:{d}{s}", .{ self.port, path });
    }

    pub fn seen(self: *const @This()) []const u8 {
        return self.seen_buf[0..self.seen_len];
    }

    fn serve(self: *@This()) void {
        while (true) {
            const stream = self.server.accept(self.io) catch return;
            defer stream.close(self.io);
            if (self.stop.load(.acquire)) return;
            self.answer(stream) catch {};
        }
    }

    fn answer(self: *@This(), stream: Io.net.Stream) !void {
        var rbuf: [4096]u8 = undefined;
        var wbuf: [1024]u8 = undefined;
        var sr = stream.reader(self.io, &rbuf);
        var sw = stream.writer(self.io, &wbuf);
        const r = &sr.interface;
        const w = &sw.interface;
        // Head, then exactly Content-Length body bytes.
        var n: usize = 0;
        var head_end: usize = 0;
        while (head_end == 0) {
            const byte = try r.takeByte();
            self.seen_buf[n] = byte;
            n += 1;
            if (n >= 4 and std.mem.eql(u8, self.seen_buf[n - 4 .. n], "\r\n\r\n")) head_end = n;
        }
        const head = self.seen_buf[0..head_end];
        const want = if (headerValue(head, "content-length")) |v| try std.fmt.parseInt(usize, v, 10) else 0;
        try r.readSliceAll(self.seen_buf[n..][0..want]);
        n += want;
        self.seen_len = n;
        _ = self.hits.fetchAdd(1, .monotonic);

        const line_end = std.mem.indexOf(u8, head, "\r\n").?;
        var parts = std.mem.tokenizeScalar(u8, head[0..line_end], ' ');
        const method = parts.next().?;
        const target = parts.next().?;
        const path = target[0 .. std.mem.indexOfScalar(u8, target, '?') orelse target.len];
        const is = std.mem.eql;
        if (is(u8, path, "/ok")) {
            try w.print("HTTP/1.1 200 OK\r\nContent-Type: text/csv\r\nContent-Length: {d}\r\n\r\n{s}", .{ body_ok.len, body_ok });
        } else if (is(u8, path, "/missing")) {
            try w.print("HTTP/1.1 404 Not Found\r\nContent-Length: {d}\r\n\r\n{s}", .{ body_missing.len, body_missing });
        } else if (is(u8, path, "/redir")) {
            // The server says `Found`; SAS's own table says `Moved Temporarily`.
            try w.writeAll("HTTP/1.1 302 Found\r\nLocation: /ok\r\nContent-Length: 0\r\n\r\n");
        } else if (is(u8, path, "/away")) {
            // Same server, another host NAME: a redirect that leaves the host.
            try w.print("HTTP/1.1 302 Found\r\nLocation: http://localhost:{d}/echo\r\nContent-Length: 0\r\n\r\n", .{self.port});
        } else if (is(u8, path, "/stay")) {
            // A RELATIVE Location, long enough to need its own merge buffer.
            try w.writeAll("HTTP/1.1 301 Moved Permanently\r\nLocation: echo?from=a-relative-location-that-is-longer-than-the-path-it-replaces\r\nContent-Length: 0\r\n\r\n");
        } else if (is(u8, path, "/loop")) {
            try w.writeAll("HTTP/1.1 302 Found\r\nLocation: /loop\r\nContent-Length: 0\r\n\r\n");
        } else if (is(u8, path, "/cut")) {
            // Declares 100 bytes, sends 10, hangs up.
            try w.writeAll("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n0123456789");
        } else if (is(u8, path, "/chunkcut")) {
            // A 0x20-byte chunk announced, 5 bytes sent, no terminating chunk.
            try w.writeAll("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n20\r\nabcde");
        } else if (is(u8, path, "/chunked")) {
            try w.writeAll("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n7\r\n, world\r\n0\r\n\r\n");
        } else if (is(u8, path, "/nolength")) {
            // HTTP/1.0 framing: the body ends where the connection does.
            try w.writeAll("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nuntil close\n");
        } else if (is(u8, path, "/gzip")) {
            try w.print("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: {d}\r\n\r\n{s}", .{ body_gzip.len, body_gzip });
        } else if (is(u8, path, "/echo")) {
            // method | content-type | x-probe | body
            const ct = headerValue(head, "content-type") orelse "-";
            const probe = headerValue(head, "x-probe") orelse "-";
            const body = self.seen_buf[head_end..n];
            const len = method.len + ct.len + probe.len + body.len + 3;
            try w.print("HTTP/1.1 200 OK\r\nContent-Length: {d}\r\n\r\n{s}|{s}|{s}|{s}", .{ len, method, ct, probe, body });
        } else if (is(u8, path, "/teapot")) {
            try w.writeAll("HTTP/1.1 418 I'm a teapot\r\nContent-Length: 0\r\n\r\n");
        } else if (is(u8, path, "/empty")) {
            try w.writeAll("HTTP/1.1 204 No Content\r\n\r\n");
        } else {
            try w.writeAll("HTTP/1.1 500 Internal Server Error\r\nContent-Length: 0\r\n\r\n");
        }
        try w.flush();
    }

    fn headerValue(head: []const u8, name: []const u8) ?[]const u8 {
        var lines = std.mem.splitSequence(u8, head, "\r\n");
        _ = lines.next();
        while (lines.next()) |line| {
            const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
            if (std.ascii.eqlIgnoreCase(line[0..colon], name)) return std.mem.trim(u8, line[colon + 1 ..], " ");
        }
        return null;
    }
} else struct {};

fn expectBody(a: std.mem.Allocator, io: Io, req: Request, status: u16, body: []const u8) !void {
    switch (try perform(a, io, req)) {
        .response => |r| {
            try std.testing.expectEqual(status, r.status);
            try std.testing.expectEqualStrings(body, r.body);
        },
        .failure => |f| {
            std.debug.print("unexpected failure {t} ({s})\n", .{ f.kind, f.cause });
            return error.TestUnexpectedResult;
        },
    }
}

fn expectFailure(a: std.mem.Allocator, io: Io, req: Request, kind: FailureKind) !void {
    switch (try perform(a, io, req)) {
        .response => |r| {
            std.debug.print("unexpected response {d}, {d} bytes\n", .{ r.status, r.body.len });
            return error.TestUnexpectedResult;
        },
        .failure => |f| try std.testing.expectEqual(kind, f.kind),
    }
}

test "FEAT-prochttp transport: complete bodies, statuses, redirects (local server)" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var srv: TestServer = undefined;
    try srv.start(io);
    defer srv.deinit();

    // 200 with a Content-Length body; the request carries what SAS sends by
    // itself (echo run: `Accept: */*`, a User-Agent, no Accept-Encoding).
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/ok") }, 200, TestServer.body_ok);
    try std.testing.expect(std.mem.startsWith(u8, srv.seen(), "GET /ok HTTP/1.1\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, srv.seen(), "Accept: */*\r\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, srv.seen(), "user-agent: opensas\r\n") != null);
    try std.testing.expect(std.ascii.indexOfIgnoreCase(srv.seen(), "accept-encoding") == null);
    try std.testing.expect(std.ascii.indexOfIgnoreCase(srv.seen(), "authorization") == null);

    // 404 is a RESPONSE (SAS: `NOTE: 404 Not Found`, no ERROR), body included.
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/missing") }, 404, TestServer.body_missing);

    // A GET follows the 302 and reports the final 200 (SAS 9.4 M9 redirect run).
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/redir") }, 200, TestServer.body_ok);
    // A POST does not: SAS reported `302 Moved Temporarily` and an empty OUT= file.
    try expectBody(a, io, .{ .method = .POST, .url = try srv.url(a, "/redir"), .body = "x=1" }, 302, "");
    // More than MAXREDIRECTS (default 5) is a failure, never a half answer.
    try expectFailure(a, io, .{ .method = .GET, .url = try srv.url(a, "/loop") }, .redirects);

    // Chunked and close-delimited bodies arrive whole; an unknown status is still a response.
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/chunked") }, 200, "hello, world");
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/nolength") }, 200, "until close\n");
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/teapot") }, 418, "");
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/empty") }, 204, "");

    // A gzip-encoded answer is stored as received (SAS wrote the raw 1F 8B … bytes).
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/gzip") }, 200, TestServer.body_gzip);
}

test "FEAT-prochttp transport: a cut-off download is a failure, never a short body" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var srv: TestServer = undefined;
    try srv.start(io);
    defer srv.deinit();

    // Content-Length: 100, ten bytes, connection closed.
    try expectFailure(a, io, .{ .method = .GET, .url = try srv.url(a, "/cut") }, .truncated);
    // A chunk announced and not finished.
    try expectFailure(a, io, .{ .method = .GET, .url = try srv.url(a, "/chunkcut") }, .truncated);
}

test "FEAT-prochttp transport: POST body, default and HEADERS content type" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var srv: TestServer = undefined;
    try srv.start(io);
    defer srv.deinit();

    const target = try srv.url(a, "/echo");
    // HEADERS wins over the default content type; a custom header rides along.
    try expectBody(a, io, .{
        .method = .POST,
        .url = target,
        .body = "{\"a\":1}",
        .headers = &.{ .{ .name = "Content-Type", .value = "application/json" }, .{ .name = "X-Probe", .value = "one" } },
    }, 200, "POST|application/json|one|{\"a\":1}");
    try std.testing.expect(std.mem.indexOf(u8, srv.seen(), "content-length: 7\r\n") != null);
    // Exactly one Content-Type line: the override replaces the default.
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, srv.seen(), "ontent-type: ") + std.mem.count(u8, srv.seen(), "ontent-Type: "));
    // Credentials given in HEADERS reach the host they were written for.
    try expectBody(a, io, .{ .method = .GET, .url = target, .headers = &.{.{ .name = "Authorization", .value = "Bearer t0ken" }} }, 200, "GET|-|-|");
    try std.testing.expect(std.mem.indexOf(u8, srv.seen(), "Authorization: Bearer t0ken\r\n") != null);

    // No HEADERS: SAS's POST default (Table 35.1; the echo run showed the same).
    try expectBody(a, io, .{ .method = .POST, .url = target, .body = "a=1&b=2" }, 200, "POST|application/x-www-form-urlencoded|-|a=1&b=2");
    // POST with no IN=: SAS sent `Content-Length: 0` and the same default type.
    try expectBody(a, io, .{ .method = .POST, .url = target }, 200, "POST|application/x-www-form-urlencoded|-|");
    try std.testing.expect(std.mem.indexOf(u8, srv.seen(), "content-length: 0\r\n") != null);
    // IN= on a GET is dropped, as SAS drops it (echo run: no body, no Content-Length).
    try expectBody(a, io, .{ .method = .GET, .url = target, .body = "zz=1" }, 200, "GET|-|-|");
    try std.testing.expect(std.ascii.indexOfIgnoreCase(srv.seen(), "content-length") == null);

    // …and follow a redirect on the same host (a relative Location)…
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/stay"), .headers = &.{ .{ .name = "Authorization", .value = "Bearer t0ken" }, .{ .name = "X-Probe", .value = "kept" } } }, 200, "GET|-|kept|");
    try std.testing.expect(std.mem.indexOf(u8, srv.seen(), "Authorization: Bearer t0ken\r\n") != null);
    try std.testing.expect(std.mem.startsWith(u8, srv.seen(), "GET /echo?from=a-relative-location-that-is-longer-than-the-path-it-replaces HTTP/1.1\r\n"));
    // …but not one that leaves it: the other headers go, the credential does not.
    try expectBody(a, io, .{ .method = .GET, .url = try srv.url(a, "/away"), .headers = &.{ .{ .name = "Authorization", .value = "Bearer t0ken" }, .{ .name = "Cookie", .value = "sid=1" }, .{ .name = "X-Probe", .value = "kept" } } }, 200, "GET|-|kept|");
    try std.testing.expect(std.mem.startsWith(u8, srv.seen(), "GET /echo "));
    try std.testing.expect(std.ascii.indexOfIgnoreCase(srv.seen(), "authorization") == null);
    try std.testing.expect(std.ascii.indexOfIgnoreCase(srv.seen(), "cookie") == null);

    // A header that would break the framing is refused before anything is sent.
    const before = srv.hits.load(.monotonic);
    try expectFailure(a, io, .{ .method = .POST, .url = target, .body = "x", .headers = &.{.{ .name = "Content-Length", .value = "99" }} }, .protocol);
    try std.testing.expectEqual(before, srv.hits.load(.monotonic));
}

test "FEAT-prochttp transport: failures before any response" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;

    try expectFailure(a, io, .{ .method = .GET, .url = "ftp://127.0.0.1/x" }, .bad_scheme);
    try expectFailure(a, io, .{ .method = .GET, .url = "not a url" }, .bad_url);
    try expectFailure(a, io, .{ .method = .GET, .url = "http:///nohost" }, .bad_url);

    // Connection refused: take an ephemeral port, close it, connect to it.
    const address = try Io.net.IpAddress.parseIp4("127.0.0.1", 0);
    var probe = try address.listen(io, .{});
    const port = probe.socket.address.getPort();
    probe.deinit(io);
    const target = try std.fmt.allocPrint(a, "http://127.0.0.1:{d}/x", .{port});
    switch (try perform(a, io, .{ .method = .GET, .url = target })) {
        .response => return error.TestUnexpectedResult,
        .failure => |f| {
            try std.testing.expectEqual(FailureKind.refused, f.kind);
            try std.testing.expectEqualStrings("127.0.0.1", f.host);
            try std.testing.expectEqual(port, f.port);
        },
    }
}

test "FEAT-prochttp: SAS's own status phrases" {
    // SAS 9.4 M9 runs (see sasPhrase): its table, not the server's wording.
    try std.testing.expectEqualStrings("OK", sasPhrase(200));
    try std.testing.expectEqualStrings("Not Found", sasPhrase(404));
    try std.testing.expectEqualStrings("Moved Temporarily", sasPhrase(302));
    try std.testing.expectEqualStrings("Gateway Time-out", sasPhrase(504));
    try std.testing.expectEqualStrings("Request-URI Too Large", sasPhrase(414));
    try std.testing.expectEqualStrings("HTTP Version not supported", sasPhrase(505));
    try std.testing.expectEqualStrings("Unprocessable Entity", sasPhrase(422));
    inline for (.{ 299, 307, 308, 416, 417, 418, 429 }) |code| try std.testing.expectEqualStrings("", sasPhrase(code));
}
