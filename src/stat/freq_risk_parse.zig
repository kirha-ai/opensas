//! Risk TABLES option parser. No inference or listing dependencies.
const std = @import("std");
const lex = @import("../lexer.zig");
const diag = @import("../diag.zig");
const infer = @import("freq_risk_inference.zig");
pub const Family = enum { binomial, difference, relative_risk, odds_ratio };
// Binomial CL methods are in SAS presentation order (Table 3.10).
pub const Method = enum { ac, blaker, exact, jeffreys, lr, logit, midp, wald, wilson, ha, mn, newcombe, waldmodified, fm };
pub const CL = struct { method: Method, correct: bool = false, bias: bool = true };
pub const Level = union(enum) { number: usize, value: []const u8 };
pub const Request = struct {
    family: Family,
    cls: []const CL = &.{},
    level: Level = .{ .number = 1 },
    column: usize = 0,
    both_columns: bool = false,
    correct: bool = false,
    norisks: bool = false,
    common: bool = false,
    printall: bool = false,
    p: f64 = 0.5,
    equal: bool = false,
    null_value: f64 = 0,
    noninf: bool = false,
    sup: bool = false,
    equiv: bool = false,
    margin: ?[2]f64 = null,
    paired_margin: bool = false,
    /// Values as written. SAS keeps a lower and an upper MARGIN= slot: a single
    /// value sets only the lower one and leaves an earlier upper value in
    /// place. P=, MARGIN= and NULL= are validated on the FINAL specification,
    /// once per table request (see Options.validate), never while parsing.
    margin_lower: ?f64 = null,
    margin_upper: ?f64 = null,
    p_raw: ?f64 = null,
    null_raw: ?f64 = null,
    variance: ?infer.Variance = null,
    method: Method = .wald,
    /// The correction of the test comes from CL=WALD(CORRECT) alone.
    correct_from_cl: bool = false,
    pub fn tests(self: Request) bool {
        return self.equal or self.noninf or self.sup or self.equiv;
    }
    fn marginTests(self: Request) bool {
        return self.noninf or self.sup or self.equiv;
    }
    /// SAS notes once per step that the EQUAL test ignores MARGIN=.
    pub fn equalIgnoresMargin(self: Request) bool {
        return self.equal and self.margin_lower != null and self.marginTests();
    }
    /// Proportions from the values as written. BINOMIAL and RISKDIFF accept
    /// percents: a value of 1 or more is divided by 100, and a MARGIN= pair is
    /// divided as a pair when either value is 1 or more in magnitude
    /// (SAS 9.4: margin=(.5,20) gives margins 0.005 and 0.2).
    fn derive(self: *Request) void {
        const percents = self.family == .binomial or self.family == .difference;
        if (self.p_raw) |v| self.p = if (v >= 1) v / 100 else v;
        if (self.null_raw) |v| self.null_value = if (self.family == .difference and @abs(v) >= 1) v / 100 else v;
        const lo = self.margin_lower orelse return;
        self.paired_margin = self.margin_upper != null;
        const hi = self.margin_upper orelse lo;
        const scale: f64 = if (percents and (@abs(lo) >= 1 or @abs(hi) >= 1)) 100 else 1;
        self.margin = .{ lo / scale, hi / scale };
    }
};
pub const Options = struct {
    binomial: ?Request = null,
    difference: ?Request = null,
    relative_risk: ?Request = null,
    odds_ratio: ?Request = null,
    senspec: bool = false,
    /// The percent-conversion notes appear once per PROC FREQ step.
    pub const Noted = struct { binomial_p: bool = false, binomial_margin: bool = false, difference_margin: bool = false, difference_null: bool = false };
    /// Diagnose one table request the way SAS 9.4 does: every request is
    /// checked, in the fixed order BINOMIAL, RISKDIFF, RELRISK whatever the
    /// order written and whatever the table's dimension, and all errors are
    /// reported before the step stops. Order and repetition are pinned on real
    /// SAS in tests/corpus/stat_freq_margin_diagnostics_*.sas.
    pub fn validate(self: Options, d: *diag.Diagnostics, noted: *Noted) !void {
        const unused = "The {s} MARGIN= value is not used unless you request an EQUIVALENCE, NONINFERIORITY, or SUPERIORITY test.";
        if (self.binomial) |b| {
            if (b.p_raw) |v| {
                if (!(v > 0 and v < 100)) {
                    try d.report(.err, 0, "The BINOMIAL P= value must be between 0 and 100.", .{});
                } else if (v >= 1 and !noted.binomial_p) {
                    noted.binomial_p = true;
                    try d.note(0, "The BINOMIAL P= value has been converted from a percent to a proportion.", .{});
                }
            }
            try percentMargin(b, "BINOMIAL", d, &noted.binomial_margin);
            if (b.margin_lower != null and !b.marginTests()) try d.note(0, unused, .{"BINOMIAL"});
        }
        if (self.difference) |rd| {
            try percentMargin(rd, "RISKDIFF", d, &noted.difference_margin);
            if (rd.equal) if (rd.null_raw) |v| {
                if (@abs(v) >= 100) {
                    try d.report(.err, 0, "The NULL= value for the RISKDIFF EQUAL test must be between -100 and 100.", .{});
                } else if (@abs(v) >= 1 and !noted.difference_null) {
                    noted.difference_null = true;
                    try d.note(0, "The NULL= value for the RISKDIFF EQUAL test has been converted from a percent to a proportion.", .{});
                }
            };
            if (rd.margin_lower != null and !rd.marginTests()) try d.note(0, unused, .{"RISKDIFF"});
        }
        if (self.relative_risk) |rr| {
            if (rr.margin_lower) |lo| {
                if (rr.margin_upper) |hi| {
                    if (lo <= 0 or hi <= 0) {
                        try d.report(.err, 0, "The RELRISK MARGIN= values must be positive.", .{});
                    } else if (lo >= hi) try d.report(.err, 0, "The lower RELRISK MARGIN= value must be less than the upper value.", .{});
                } else if (lo <= 0) {
                    try d.report(.err, 0, "The RELRISK MARGIN= value must be a positive number.", .{});
                } else {
                    if (rr.noninf and lo > 1) try d.note(0, "The MARGIN= value for the RELRISK NONINF test is greater than 1.", .{});
                    // SAS 9.4 writes this note for every single MARGIN= value
                    // given with SUP, whichever side of 1 it lies on (probed
                    // at 0.5, 0.8, 0.9, 1, 1.1, 1.2 and 1.25).
                    if (rr.sup) try d.note(0, "The MARGIN= value for the RELRISK SUP test is less than 1.", .{});
                    if (rr.equiv and lo >= 1) try d.report(.err, 0, "The MARGIN= value for the RELRISK EQUIV test must be less than 1 when an upper MARGIN= value is not specified.", .{});
                }
            }
            if (rr.equal and rr.null_value <= 0) try d.report(.err, 0, "The NULL= value for the RELRISK EQUAL test must be a positive number.", .{});
            if (rr.margin_lower != null and !rr.marginTests()) try d.note(0, unused, .{"RELRISK"});
        }
    }
    fn percentMargin(req: Request, comptime family: []const u8, d: *diag.Diagnostics, noted: *bool) !void {
        const lo = req.margin_lower orelse return;
        var converted = false;
        if (req.margin_upper) |hi| {
            if (@abs(lo) >= 100 or @abs(hi) >= 100) {
                try d.report(.err, 0, "The " ++ family ++ " MARGIN= values must be between -100 and 100.", .{});
            } else if (lo >= hi) {
                try d.report(.err, 0, "The lower " ++ family ++ " MARGIN= value must be less than the upper value.", .{});
            } else converted = @abs(lo) >= 1 or @abs(hi) >= 1;
        } else if (lo <= 0) {
            try d.report(.err, 0, "The " ++ family ++ " MARGIN= value must be a positive number.", .{});
        } else if (lo >= 100) {
            try d.report(.err, 0, "The " ++ family ++ " MARGIN= value must be between 0 and 100.", .{});
        } else converted = lo >= 1;
        if (!converted or noted.*) return;
        noted.* = true;
        if (req.margin_upper != null) {
            try d.note(0, "The " ++ family ++ " MARGIN= values have been converted from percents to proportions.", .{});
        } else try d.note(0, "The " ++ family ++ " MARGIN= value has been converted from a percent to a proportion.", .{});
    }
    pub fn any(self: Options) bool {
        return self.binomial != null or self.difference != null or self.relative_risk != null or self.odds_ratio != null or self.senspec;
    }
};
pub fn gap(d: *diag.Diagnostics, line: usize, feature: []const u8) diag.Error {
    diag.markGap();
    return d.fail(error.ExecError, line, "PROC FREQ: {s} is not yet supported", .{feature});
}
fn kw(t: lex.Token, s: []const u8) bool {
    return t.tag == .name and std.ascii.eqlIgnoreCase(t.text, s);
}
const Reader = struct {
    a: std.mem.Allocator,
    t: []const lex.Token,
    i: usize,
    d: *diag.Diagnostics,
    fn at(self: Reader, tag: lex.Tag) bool {
        return self.i < self.t.len and self.t[self.i].tag == tag;
    }
    fn is(self: Reader, s: []const u8) bool {
        return self.i < self.t.len and kw(self.t[self.i], s);
    }
    fn fail(self: Reader, message: []const u8) diag.Error {
        return self.d.fail(error.ParseError, if (self.i < self.t.len) self.t[self.i].line else 0, "PROC FREQ: {s}", .{message});
    }
    fn expect(self: *Reader, tag: lex.Tag) diag.Error!void {
        if (!self.at(tag)) return self.fail("malformed risk option");
        self.i += 1;
    }
    fn number(self: *Reader) diag.Error!f64 {
        var sign: f64 = 1;
        if (self.at(.minus)) {
            sign = -1;
            self.i += 1;
        } else if (self.at(.plus)) self.i += 1;
        if (!self.at(.number)) return self.fail("expected numeric risk option");
        const n = std.fmt.parseFloat(f64, self.t[self.i].text) catch return self.fail("invalid risk number");
        self.i += 1;
        if (!std.math.isFinite(n)) return self.fail("risk option must be finite");
        return sign * n;
    }
    fn binomialLevel(self: *Reader) diag.Error!Level {
        if (self.at(.string)) {
            const token = self.t[self.i];
            self.i += 1;
            return .{ .value = if (token.empty_quoted_literal) "" else token.text };
        }
        const negative = self.at(.minus);
        if (negative or self.at(.plus)) self.i += 1;
        const digits = if (self.at(.number)) self.t[self.i].text else "";
        if (digits.len == 0 or std.mem.findNone(u8, digits, "0123456789") != null) {
            try self.d.numberedError("22-322", "Syntax error, expecting one of the following: a quoted string, an integer constant.");
            try self.d.numberedError("76-322", "Syntax error, statement will be ignored.");
            return error.ParseError;
        }
        self.i += 1;
        // SAS reads the integer spelling into a double before converting it
        // to a signed index; half a double ULP below 2^63 already overflows.
        const value = std.fmt.parseFloat(f64, digits) catch std.math.inf(f64);
        if (negative or value == 0) return self.d.fail(error.ParseError, 0, "The BINOMIAL LEVEL= value must be a positive integer.", .{});
        if (value >= 0x1p63) {
            try self.d.report(.err, 0, "Domain error.", .{});
            return self.d.fail(error.ExecError, 0, "Termination due to Floating Point Exception", .{});
        }
        const index: u64 = @intFromFloat(value);
        return .{ .number = std.math.cast(usize, index) orelse std.math.maxInt(usize) };
    }

    fn testMethod(self: *Reader, family: Family) diag.Error!Method {
        const difference = family == .difference;
        if (self.at(.name)) {
            const t = self.t[self.i];
            self.i += 1;
            if (kw(t, "wald")) return .wald;
            if (kw(t, "fm") or kw(t, "mn") or kw(t, "score")) return .fm;
            if (difference) {
                if (kw(t, "ha")) return .ha;
                if (kw(t, "newcombe") or kw(t, "wilson")) return .newcombe;
            } else {
                if (kw(t, "log")) return .wald;
                if (kw(t, "waldmodified")) return .waldmodified;
                if (kw(t, "lr") or kw(t, "likelihoodratio")) return .lr;
            }
        }
        try self.d.numberedError("22-322", if (difference)
            "Syntax error, expecting one of the following: FM, HA, MN, NEWCOMBE, SCORE, WALD, WILSON."
        else
            "Syntax error, expecting one of the following: FM, LIKELIHOODRATIO, LOG, LR, MN, SCORE, WALD, WALDMODIFIED.");
        try self.d.numberedError("76-322", "Syntax error, statement will be ignored.");
        return error.ParseError;
    }
    fn confidenceMethod(self: *Reader, family: Family) diag.Error!Method {
        if (!self.at(.name)) return self.fail("expected risk method name");
        const t = self.t[self.i];
        self.i += 1;
        if ((kw(t, "agresticoull") or kw(t, "clopperpearson")) and family != .binomial) return self.fail("binomial method alias used for another family");
        if ((kw(t, "agresticaffo") or kw(t, "mn")) and family != .difference) return self.fail("risk difference method alias used for another family");
        const m: Method = if (kw(t, "wald")) .wald else if (kw(t, "waldmodified")) .waldmodified else if (kw(t, "lr") or kw(t, "likelihoodratio")) .lr else if (kw(t, "exact") or kw(t, "clopperpearson")) .exact else if (kw(t, "midp")) .midp else if (kw(t, "ac") or kw(t, "agresticoull") or kw(t, "agresticaffo")) .ac else if (kw(t, "jeffreys")) .jeffreys else if (kw(t, "logit")) .logit else if (kw(t, "wilson")) .wilson else if (kw(t, "ha")) .ha else if (kw(t, "newcombe")) .newcombe else if (kw(t, "mn")) .mn else if (kw(t, "fm")) .fm else if (kw(t, "score")) (if (family == .binomial) .wilson else .mn) else if (kw(t, "blaker")) .blaker else return self.fail("invalid risk method");
        const valid = switch (family) {
            .binomial => m == .wald or m == .exact or m == .blaker or m == .ac or m == .jeffreys or m == .lr or m == .logit or m == .midp or m == .wilson,
            .difference => m == .wald or m == .exact or m == .ac or m == .ha or m == .mn or m == .newcombe,
            .relative_risk => m == .wald or m == .waldmodified or m == .exact or m == .mn or m == .lr,
            .odds_ratio => m == .wald or m == .waldmodified or m == .exact or m == .mn or m == .lr or m == .midp,
        };
        if (!valid) return self.fail("method is not valid for this risk analysis");
        // Non-binomial EXACT limits are dispatched by freq_exact_public after
        // table construction; preserve the typed request here.
        return m;
    }
    fn confidence(self: *Reader, req: *Request, explicit_cl: bool) diag.Error!void {
        if (explicit_cl) try self.expect(.eq);
        const list = explicit_cl and self.at(.lparen);
        if (list) self.i += 1;
        var cls: std.ArrayList(CL) = .empty;
        try cls.appendSlice(self.a, req.cls);
        while (true) {
            // BINOMIAL(CL=ALL): Agresti-Coull, Clopper-Pearson, Jeffreys, Wald
            // and Wilson limits (SAS 9.4 M9 listing).
            if (req.family == .binomial and self.is("all")) {
                self.i += 1;
                for ([_]Method{ .ac, .exact, .jeffreys, .wald, .wilson }) |method| {
                    var pos: usize = 0;
                    while (pos < cls.items.len and @intFromEnum(cls.items[pos].method) < @intFromEnum(method)) pos += 1;
                    if (pos == cls.items.len or cls.items[pos].method != method) try cls.insert(self.a, pos, .{ .method = method });
                }
                if (!list or self.at(.rparen)) break;
                if (self.at(.comma)) self.i += 1;
                continue;
            }
            var cl = CL{ .method = try self.confidenceMethod(req.family) };
            if (self.at(.lparen)) {
                self.i += 1;
                if (req.family == .difference and cl.method == .mn and self.is("mee")) {
                    self.i += 1;
                    cl.bias = false;
                } else {
                    if (!self.is("correct")) return self.fail("expected CORRECT or risk-difference MEE in confidence method");
                    self.i += 1;
                    if ((req.family == .odds_ratio or req.family == .relative_risk) and cl.method != .mn) return self.fail("CORRECT suboption is only valid for score limits");
                    if (cl.method == .mn) {
                        try self.expect(.eq);
                        if (!self.is("no")) return self.fail("score CORRECT must be NO; MEE is a separate suboption");
                        self.i += 1;
                        cl.bias = false;
                    } else if (cl.method == .wald or cl.method == .wilson or cl.method == .newcombe) cl.correct = true else return self.fail("CORRECT is not valid for this method");
                }
                try self.expect(.rparen);
            }
            if (req.family == .binomial) {
                var pos: usize = 0;
                while (pos < cls.items.len and @intFromEnum(cls.items[pos].method) < @intFromEnum(cl.method)) pos += 1;
                if (pos < cls.items.len and cls.items[pos].method == cl.method) {
                    // Repeated aliases request a single interval. A correction
                    // requested in any occurrence applies to that interval.
                    cls.items[pos].correct = cls.items[pos].correct or cl.correct;
                } else try cls.insert(self.a, pos, cl);
            } else try cls.append(self.a, cl);
            if (!list or self.at(.rparen)) break;
            if (self.at(.comma)) self.i += 1;
        }
        if (list) try self.expect(.rparen);
        req.cls = try cls.toOwnedSlice(self.a);
    }
    fn options(self: *Reader, req: *Request) diag.Error!void {
        try self.expect(.lparen);
        while (!self.at(.rparen)) {
            if (!self.at(.name)) return self.fail("expected risk suboption");
            const token = self.t[self.i];
            self.i += 1;
            if (kw(token, "cl")) {
                try self.confidence(req, true);
                continue;
            }
            if (kw(token, "common") and req.family == .difference) {
                req.common = true;
                continue;
            }
            if (kw(token, "outlevel") and req.family == .binomial) return gap(self.d, token.line, "BINOMIAL OUTLEVEL output datasets");
            if (kw(token, "correct") and (req.family == .binomial or req.family == .difference)) {
                req.correct = true;
                continue;
            }
            if (kw(token, "norisks") and req.family == .difference) {
                req.norisks = true;
                continue;
            }
            if (kw(token, "printall") and req.family == .relative_risk) {
                req.printall = true;
                continue;
            }
            if (req.family == .odds_ratio) return self.fail("OR accepts only CL");
            if (kw(token, "noninf") or kw(token, "noninferiority")) {
                req.noninf = true;
                continue;
            }
            if (kw(token, "sup") or kw(token, "superiority")) {
                req.sup = true;
                continue;
            }
            if (kw(token, "equiv") or kw(token, "equivalence")) {
                req.equiv = true;
                continue;
            }
            if (kw(token, "equal") and req.family != .binomial) {
                req.equal = true;
                if (self.at(.lparen)) {
                    self.i += 1;
                    if (!self.is("null")) return self.fail("EQUAL accepts NULL=");
                    self.i += 1;
                    try self.expect(.eq);
                    const null_value = try self.number();
                    // Beyond +-100 SAS rejects the value while parsing.
                    if (req.family == .difference and @abs(null_value) > 100) return self.d.fail(error.ParseError, 0, "The parameter value {d} is not within the required range of -100 and 100.", .{null_value});
                    req.null_raw = null_value;
                    try self.expect(.rparen);
                }
                continue;
            }
            // Example 3.4 also writes the individual binomial interval methods
            // directly, interspersed with the other BINOMIAL options.
            if (req.family == .binomial and !self.at(.eq)) {
                self.i -= 1;
                try self.confidence(req, false);
                continue;
            }
            try self.expect(.eq);
            if (kw(token, "level") and req.family == .binomial) {
                req.level = try self.binomialLevel();
            } else if (kw(token, "column") and req.family != .binomial) {
                if (req.family == .difference and self.is("both")) {
                    req.both_columns = true;
                    self.i += 1;
                } else {
                    const v = try self.number();
                    if (v != 1 and v != 2) return self.fail("COLUMN must be 1 or 2");
                    req.column = if (v == 1) 0 else 1;
                    req.both_columns = false;
                }
            } else if (kw(token, "p") and req.family == .binomial) {
                req.p_raw = try self.number();
            } else if (kw(token, "var") and req.family != .relative_risk) {
                if (self.is("null")) req.variance = .null_value else if (self.is("sample")) req.variance = .sample else return self.fail("VAR must be NULL or SAMPLE");
                self.i += 1;
            } else if (kw(token, "method") and req.family != .binomial) {
                req.method = try self.testMethod(req.family);
            } else if (kw(token, "margin")) {
                // MARGIN=value, MARGIN=(value), MARGIN=(lower, upper) and
                // MARGIN=lower, upper are all SAS 9.4 spellings.
                const grouped = self.at(.lparen);
                if (grouped) self.i += 1;
                req.margin_lower = try self.number();
                if (self.at(.comma)) {
                    self.i += 1;
                    req.margin_upper = try self.number();
                } else if (grouped and !self.at(.rparen)) {
                    try self.d.numberedError("78-322", "Expecting a ','.");
                    return error.ParseError;
                }
                if (grouped) try self.expect(.rparen);
            } else return self.fail("unknown risk suboption");
        }
        self.i += 1;
    }
};
pub fn consumeTableOption(a: std.mem.Allocator, tokens: []const lex.Token, index: *usize, opts: *Options, d: *diag.Diagnostics) diag.Error!bool {
    if (index.* >= tokens.len) return false;
    const t = tokens[index.*];
    if (kw(t, "senspec")) {
        opts.senspec = true;
        index.* += 1;
        return true;
    }
    const family: Family = if (kw(t, "binomial") or kw(t, "bin")) .binomial else if (kw(t, "riskdiff")) .difference else if (kw(t, "relrisk")) .relative_risk else if (kw(t, "or") or kw(t, "oddsratio")) .odds_ratio else return false;
    const previous = switch (family) {
        .binomial => opts.binomial,
        .difference => opts.difference,
        .relative_risk => opts.relative_risk,
        .odds_ratio => opts.odds_ratio,
    };
    var req = previous orelse Request{ .family = family, .null_value = if (family == .relative_risk) 1 else 0 };
    var r = Reader{ .a = a, .t = tokens, .i = index.* + 1, .d = d };
    if (r.at(.lparen)) try r.options(&req);
    req.derive();
    switch (family) {
        .binomial => opts.binomial = req,
        .difference => opts.difference = req,
        .relative_risk => opts.relative_risk = req,
        .odds_ratio => opts.odds_ratio = req,
    }
    index.* = r.i;
    return true;
}

test "FEAT-freq-risk parser aliases percent nulls and method controls" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const tokens = try lex.tokenize(a, "bin(level='Event' p=1 equiv margin=(-20,30) var=null cl=(ac score(correct) exact)) riskdiff(column=2 equal(null=10) method=score cl=(mn(mee) newcombe(correct))) relrisk(sup margin=1.25 method=lr printall) oddsratio(cl=(score(correct=no) midp)) senspec;", &d);
    var i: usize = 0;
    var opts = Options{};
    while (tokens[i].tag != .semicolon) try std.testing.expect(try consumeTableOption(a, tokens, &i, &opts, &d));
    try std.testing.expectApproxEqAbs(@as(f64, 0.01), opts.binomial.?.p, 1e-15);
    try std.testing.expectEqualStrings("Event", opts.binomial.?.level.value);
    try std.testing.expectEqual(@as(f64, -0.2), opts.binomial.?.margin.?[0]);
    try std.testing.expect(opts.binomial.?.cls[2].correct);
    try std.testing.expectEqual(@as(usize, 1), opts.difference.?.column);
    try std.testing.expectEqual(@as(f64, 0.1), opts.difference.?.null_value);
    try std.testing.expect(!opts.difference.?.cls[0].bias);
    try std.testing.expectEqual(Method.fm, opts.difference.?.method);
    try std.testing.expect(opts.relative_risk.?.printall and opts.senspec);
    try std.testing.expect(!opts.odds_ratio.?.cls[0].bias);
}
test "PROC FREQ Example 3.4 bare binomial intervals and test options" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const tokens = try lex.tokenize(a, "binomial(ac wilson exact) alpha=.1; binomial(equiv p=.28 margin=.1);", &d);
    var opts = Options{};
    var i: usize = 0;
    try std.testing.expect(try consumeTableOption(a, tokens, &i, &opts, &d));
    try std.testing.expect(kw(tokens[i], "alpha"));
    const cls = opts.binomial.?.cls;
    try std.testing.expectEqual(@as(usize, 3), cls.len);
    try std.testing.expectEqual(Method.ac, cls[0].method);
    try std.testing.expectEqual(Method.exact, cls[1].method);
    try std.testing.expectEqual(Method.wilson, cls[2].method);
    i += 4;
    opts = .{};
    try std.testing.expect(try consumeTableOption(a, tokens, &i, &opts, &d));
    try std.testing.expect(opts.binomial.?.equiv);
    try std.testing.expectEqual(@as(f64, 0.28), opts.binomial.?.p);
    try std.testing.expectEqual([2]f64{ 0.1, 0.1 }, opts.binomial.?.margin.?);
}
test "PROC FREQ repeated binomial CL aliases keep the corrected interval" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d = diag.Diagnostics.init(a);
    const tokens = try lex.tokenize(a, "binomial(wilson cl=(wald(correct) ac wald score(correct) score))", &d);
    var opts = Options{};
    var i: usize = 0;
    try std.testing.expect(try consumeTableOption(a, tokens, &i, &opts, &d));
    const cls = opts.binomial.?.cls;
    try std.testing.expectEqual(@as(usize, 3), cls.len);
    try std.testing.expectEqual(CL{ .method = .ac }, cls[0]);
    try std.testing.expectEqual(CL{ .method = .wald, .correct = true }, cls[1]);
    try std.testing.expectEqual(CL{ .method = .wilson, .correct = true }, cls[2]);
}
test "FEAT-freq-risk parser captures invalid requests versus pending dependencies" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "bin(ac(correct))", "bin(ha)", "bin(unknown)", "bin(level=0)", "bin(equiv margin=(-.1 .1))", "riskdiff(equal(null=150))", "riskdiff(column=3)", "riskdiff(method=typo)", "or(cl=agresticoull)", "relrisk(cl=wald(correct))", "riskdiff(cl=mn(correct=mee))", "relrisk(cl=score(mee))" }) |source| {
        var d = diag.Diagnostics.init(a);
        const t = try lex.tokenize(a, source, &d);
        var i: usize = 0;
        var opts = Options{};
        diag.resetGap();
        defer diag.resetGap();
        try std.testing.expectError(error.ParseError, consumeTableOption(a, t, &i, &opts, &d));
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(!diag.gapHit());
    }
    for ([_][]const u8{"bin(outlevel)"}) |source| {
        var d = diag.Diagnostics.init(a);
        const t = try lex.tokenize(a, source, &d);
        var i: usize = 0;
        var opts = Options{};
        diag.resetGap();
        defer diag.resetGap();
        try std.testing.expectError(error.ExecError, consumeTableOption(a, t, &i, &opts, &d));
        try std.testing.expect(d.hasErrors());
        try std.testing.expect(diag.gapHit());
    }
}
