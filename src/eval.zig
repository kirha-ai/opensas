//! Expression evaluator — `(ast.Expr, *Pdv) → Value`. Walks the immutable AST
//! (M0.2), reads variables from the PDV (M0.3), and returns a SAS `Value` (M0.1).
//! Matches the lexer's house style: small error set, arena allocation, names
//! compared case-insensitively (via the PDV).
//!
//! The SAS semantics that actually bite here:
//!   * Missing *propagates* through arithmetic (`. + 1` → `.`) but does NOT in
//!     comparisons — there, missing is simply the lowest value (`. < 5` is true).
//!   * Every comparison / logical op yields a numeric `1` or `0`, never a bool.
//!   * A char used in arithmetic/comparison auto-converts to numeric; a numeric
//!     used in `||` auto-converts to char.
//!   * Runtime mishaps (divide-by-zero, bad numeric text) are NOTEs + a missing
//!     result — SAS keeps going. The exceptions: an out-of-range array subscript
//!     is a SAS execution ERROR that aborts the DATA step via `error.ExecError`
//!     (BUG-arrayoorerror); `OutOfMemory` comes from the arena.
//!
//! Functions (`sum(...)`, `substr(...)`) are Track B2, a separate file that
//! depends on this one. To avoid a circular import, calls dispatch through an
//! optional `call_fn` hook that B2 installs; unset, a call is an unsupported
//! diagnostic returning missing. ponytail: one nullable hook for a known
//! consumer, not a plugin registry.

const std = @import("std");
const ast = @import("ast.zig");
const diag = @import("diag.zig");
const pdv_mod = @import("pdv.zig");
const prx = @import("prx.zig");
const Value = @import("value.zig").Value;
const format = @import("format.zig"); // expandYear — the shared YEARCUTOFF window (BUG-date-literal-2digityear)

// diag.Error (OutOfMemory + Lex/Parse/ExecError) so an out-of-range array
// subscript can abort the DATA step LOUD (BUG-arrayoorerror), mirroring
// exec.zig's Error. A superset of the old Allocator.Error, so every existing
// `try` still type-checks.
pub const Error = diag.Error;

/// B2 installs one of these to resolve function calls. Args are already
/// evaluated (SAS built-ins are all eager). The hook may allocate in
/// `ev.arena` and report through `ev.diags`.
pub const CallFn = *const fn (ev: *Evaluator, name: []const u8, args: []const Value) Error!Value;

/// PERF-inlist: a literal `x in (v1,…,vK)` is desugared (parser_expr `parseInList`)
/// into a left-leaning `x=v1 or x=v2 or …` chain, so eval re-walked a K-deep tree
/// per row → O(rows·K). Homogeneous numeric or character literal lists of at
/// least IN_SET_MIN elements become a membership set, probed O(1)/row. NOT IN
/// (`and` of `ne`) uses the same set, negated. Other shapes keep the OR-chain.
const IN_SET_MIN = 8;
const InSet = struct {
    negated: bool, // true: NOT IN (and-of-ne); false: IN (or-of-eq)
    var_name: []const u8, // the shared lhs variable
    set: union(enum) {
        num: std.AutoHashMapUnmanaged(u64, void), // canonical f64 bits
        str: std.StringHashMapUnmanaged(void), // trailing blanks trimmed
    },
};

/// The `o` modifier's frozen arguments (see Evaluator.o_frozen).
pub const OFrozen = std.AutoHashMapUnmanaged(usize, []const ?[]const u8);
/// PROC SQL evaluates one statement through many short-lived Evaluators (one
/// per group, per correlated subquery row, ...), and SAS freezes an `o` call
/// site for the whole statement: sql.zig points this at a per-statement map
/// while a statement runs. Null: the Evaluator's own map (a DATA step).
pub var o_statement: ?*OFrozen = null;
pub var o_statement_arena: std.mem.Allocator = undefined;

/// NOTE-fnargnoteposition: the function call being dispatched. SAS 9.4 ends
/// an invalid-argument NOTE with the call's place and, for most functions,
/// shows the argument values: `Invalid argument to function MORT(1,2,3,4) at
/// line 14 column 7.` — the line and the 1-based column of the function NAME.
/// `exprs` is empty when an OF list changed the argument count.
pub const FnSite = struct {
    line: usize,
    col: usize,
    exprs: []const ast.Expr,
    args: []const Value,
};

pub const Evaluator = struct {
    arena: std.mem.Allocator,
    pdv: *pdv_mod.Pdv,
    diags: *diag.Diagnostics,
    call_fn: ?CallFn = null,
    /// Set by evalCall around the dispatch (and by exec.zig for a CALL
    /// routine); functions.zig's invalid-argument NOTEs read it.
    fn_site: ?FnSite = null,
    /// A WHERE expression is being evaluated: SAS prints no place for a
    /// function call there (it logs a WARNING about the clause instead).
    where_clause: bool = false,
    /// PROC SQL: `||` accepts only character operands (SAS 9.4: "ERROR: Concatenation (||)
    /// requires character operands."); the DATA step converts numerics (BUG-missingrender).
    strict_concat: bool = false,
    // CALL SET links belong to one DATA step, never to a global PDV pointer.
    set_links: std.AutoHashMapUnmanaged(u64, @import("dsfns.zig").SetBinding) = .empty,
    fetch_message: []const u8 = "",
    /// LAG/DIF state (semantics live in functions.zig). Keyed per call site;
    /// each value is that call's FIFO of recent inputs. Holds `Value` (not just
    /// f64) so `lag()` of a CHARACTER variable returns the prior row's string
    /// (BUG-lagchar); DIF still coerces to numeric. Fresh per Evaluator — i.e.
    /// per DATA step — so it resets between steps but survives the iteration loop.
    lag: std.StringHashMapUnmanaged(std.ArrayList(Value)) = .empty,
    /// Allocator for cross-iteration state (the `lag` map and its FIFOs/RNG
    /// streams): the DATA-step executor swaps `arena` to a per-row scratch
    /// (BUG-datastepoom), so state that must survive a row lives here instead.
    /// Null → `arena` (single-arena users unchanged).
    state_arena: ?std.mem.Allocator = null,
    /// PERF-inlist: recognized IN/NOT-IN chains, keyed by the chain's root node
    /// (`*const ast.Expr`, stable across rows). `null` = examined, not optimizable
    /// (cached so we don't re-walk it each row). Lives in `state_arena` like `lag`.
    in_sets: std.AutoHashMapUnmanaged(*const ast.Expr, ?InSet) = .empty,
    /// SAS compiles a literal PRXPARSE once per call site, then returns that
    /// site's ID on later rows. Separate sites and variable patterns get new IDs.
    prx_literal_ids: std.AutoHashMapUnmanaged(*const ast.Expr, u32) = .empty,
    /// GAP-findwmore: the `o` modifier of FINDC / COUNTC / FINDW / SCAN / COUNTW /
    /// COMPRESS. SAS 9.4 processes the character-list and modifier arguments of
    /// such a call ONCE: from the first call that carries `o`, that call site
    /// keeps both for the rest of the step, whatever the arguments hold later
    /// (measured: `do c='c','a'; r=findc('xaybzc',c,'o'); end;` is 6 and 6). The
    /// frozen argument values, by argument index, keyed by call site.
    /// The key is the address of the call's NAME in the source text, not of the
    /// AST node: PROC SQL parses a select item again for every row, and SAS
    /// freezes there too (GAP-findwrest).
    o_frozen: OFrozen = .empty,
    /// %SYSFUNC / %SCAN: a SCAN that finds no word yields nothing there, not the
    /// one blank the DATA step and PROC SQL get.
    in_sysfunc: bool = false,
    /// True while a frozen call site replays its modifiers: SAS warned about an
    /// invalid letter once, when it processed them.
    o_replay: bool = false,
    /// BUG-declaredobjnamevalue: the names this DATA step declared as COMPONENT
    /// OBJECTS (`declare hash h;` / `declare hiter hi;` / `h = _new_ hash();`).
    /// Component Objects Ref printed p.12: "The DECLARE statement tells the
    /// compiler that the object reference myhash is of type hash" — the name is
    /// an object reference, not a numeric or character variable, so it has no
    /// value for `evalVariable` to hand back. The executor owns the list (one
    /// per step, filled by its compile walk) and we hold a POINTER, so a later
    /// declare is visible without re-wiring. Null in every other Evaluator
    /// (SQL / PROC / macro / informat): those namespaces have no objects.
    objects: ?*const std.ArrayList([]const u8) = null,

    pub fn stateArena(self: *const Evaluator) std.mem.Allocator {
        return self.state_arena orelse self.arena;
    }

    pub fn eval(self: *Evaluator, e: *const ast.Expr) Error!Value {
        return switch (e.*) {
            .num => |x| .{ .num = x },
            .str => |s| .{ .str = s },
            .missing => Value.missing,
            .variable => |name| self.evalVariable(name),
            .unary => |u| self.evalUnary(u),
            // PERF-inlist: an OR/AND chain may be an all-literal IN/NOT-IN — probe
            // the membership-set fast path (falls through to evalBinary if not).
            .binary => |b| if (b.op == .@"or" or b.op == .@"and") self.evalOrAnd(e, b) else self.evalBinary(b),
            .call => |c| self.evalCall(e, c),
            .array_ref => |ar| self.evalArrayRef(ar),
        };
    }

    /// THE one point where a bare name becomes a value — every EXPRESSION
    /// position routes here: an assignment RHS, an IF/SELECT condition, a DO
    /// bound, an array subscript, a function argument, a hash method's
    /// `key:`/`data:` slot, WHERE. (A PUT item is not an `ast.Expr` and is the
    /// one exception — see `rejectObjectName` below.)
    ///
    /// BUG-declaredobjnamevalue: a DATA-step component-object reference shares
    /// the variable namespace but is NOT a value, so `x = h + 1;` and
    /// `h.add(key: 1, data: inner);` used to fabricate a numeric missing and
    /// exit 0 — the silent-wrong-answer class D-002 exists to prevent. The
    /// SAS 9.4 volumes give no verbatim log text for this, so the BASIS is the
    /// house fail-loud rule plus the type fact cited at `objects` above. rc 1,
    /// not 2: writing an object name where a value belongs is invalid SAS, a
    /// user error (D-009), so it must NOT be routed through `failGap`.
    /// ponytail: checked at the READ, so a never-executed `if 0 then x = h;`
    /// stays quiet where SAS 9.4 rejects it at compile time — no value is
    /// fabricated either way; add a compile-pass scan if a program needs the
    /// earlier report.
    fn evalVariable(self: *Evaluator, name: []const u8) Error!Value {
        try self.rejectObjectName(name);
        // Unknown variable → numeric missing. Auto-declaring it (with the
        // SAS "uninitialized" NOTE) is the executor's job, not the evaluator's.
        return self.pdv.get(name) orelse Value.missing;
    }

    /// The BUG-declaredobjnamevalue predicate, kept `pub` for its ONE other
    /// entry class: a PUT item is not an `ast.Expr`, so exec.zig's PUT renderer
    /// reads the PDV itself and never reaches `evalVariable` — `put h;` printed
    /// a fabricated `.` at exit 0 for the same reason `x = h + 1;` did. Two
    /// entry classes, one predicate, one message (the shape
    /// BUG-hashofhashexplicit settled), so the two cannot drift apart.
    pub fn rejectObjectName(self: *Evaluator, name: []const u8) Error!void {
        if (self.objects) |objs| for (objs.items) |o| {
            if (std.ascii.eqlIgnoreCase(o, name))
                return self.diags.fail(error.ExecError, 0, "Object {s} cannot be used as a value: {s} is a DATA step component object reference (declare hash/hiter), not a numeric or character variable.", .{ name, name });
        };
    }

    /// `a{i}`: evaluate the subscript, then read the i-th (1-based) member
    /// variable from the PDV. A missing subscript → missing; an out-of-range one
    /// is a SAS ERROR that halts the step (BUG-arrayoorerror, see subscriptOor).
    /// A special-list array (`array v{*} _numeric_;`) resolves its members from the
    /// live PDV here (GH#48). The parser folds `{lo:hi}` subscripts to 1-based
    /// offsets at parse time (ARRAY-lobound), so the span checked is always 1..N.
    fn evalArrayRef(self: *Evaluator, ar: ast.ArrayRef) Error!Value {
        return self.pdv.get(try self.arrayElemName(ar)) orelse Value.missing;
    }

    /// The backing variable NAME of an array element reference: evaluates the
    /// subscript once and range-checks it (an out-of-range subscript aborts).
    fn arrayElemName(self: *Evaluator, ar: ast.ArrayRef) Error![]const u8 {
        const elements = if (ar.special) |k| try specialArrayMembers(self.arena, self.pdv, ar.name, k) else ar.elements;
        const x = try self.toNum(try self.eval(ar.index));
        // Compare against bounds as a float first: a huge/negative subscript may
        // not fit i64, so guard before @intFromFloat (which panics on overflow).
        // A MISSING (NaN) subscript is out of range too (BUG-arraysubmissing): NaN
        // fails every `<`/`>` compare, so it must be caught explicitly or it slips
        // past the span check — SAS 9.4 halts the step, same as any OOR.
        const xf = @floor(x);
        if (std.math.isNan(x) or xf < 1 or xf > @as(f64, @floatFromInt(elements.len)))
            return self.subscriptOor(xf, ar.name, ar.line);
        const i: i64 = @intFromFloat(xf);
        return elements[@intCast(i - 1)];
    }

    /// BUG-arrayoorerror: SAS 9.4 treats an out-of-range array subscript as an
    /// execution-time ERROR ("Array subscript out of range") that sets _ERROR_=1
    /// and stops the DATA step at the offending statement — a soft set-to-missing
    /// would let a bad index sail through a clinical program. Fail loud: report
    /// the ERROR, flag _ERROR_, and abort the step via ExecError. `line` is the
    /// source line of the subscript reference (NOTE-arrayoorlineno; 0 = unknown,
    /// e.g. a synthetic index); tokens carry no column, so column stays 0.
    fn subscriptOor(self: *Evaluator, xf: f64, name: []const u8, line: usize) Error {
        const e = self.diags.fail(error.ExecError, line, "Array subscript {d} out of range for {s} at line {d} column 0.", .{ xf, name, line });
        self.setError() catch {}; // _ERROR_=1; losing it to OOM doesn't soften the abort
        return e;
    }

    fn evalUnary(self: *Evaluator, u: ast.Unary) Error!Value {
        const v = try self.eval(u.operand);
        return switch (u.op) {
            .neg => blk: {
                const x = try self.toNum(v);
                break :blk if (std.math.isNan(x)) Value.missing else .{ .num = -x };
            },
            .not => boolVal(!v.truthy()), // NOT of missing/blank is 1 (they are false)
        };
    }

    fn evalBinary(self: *Evaluator, b: ast.Binary) Error!Value {
        // SAS does not short-circuit; both sides always evaluate.
        const l = try self.eval(b.lhs);
        const r = try self.eval(b.rhs);
        return switch (b.op) {
            .add, .sub, .mul, .div, .pow => self.arith(b.op, l, r),
            // MIN (`><`) / MAX (`<>`) operators: return the smaller/larger operand
            // by SAS ordering (missing ranks lowest, via cmp). A tie keeps l.
            .min => if (try self.cmp(l, r) == .gt) r else l,
            .max => if (try self.cmp(l, r) == .lt) r else l,
            .eq => boolVal(try self.cmp(l, r) == .eq),
            .ne => boolVal(try self.cmp(l, r) != .eq),
            .lt => boolVal(try self.cmp(l, r) == .lt),
            .le => boolVal(try self.cmp(l, r) != .gt),
            .gt => boolVal(try self.cmp(l, r) == .gt),
            .ge => boolVal(try self.cmp(l, r) != .lt),
            .@"and" => boolVal(l.truthy() and r.truthy()),
            .@"or" => boolVal(l.truthy() or r.truthy()),
            .concat => if (self.strict_concat and (l == .num or r == .num))
                return self.diags.fail(error.ExecError, 0, "Concatenation (||) requires character operands.", .{})
            else .{ .str = try std.mem.concat(self.arena, u8, &.{ try self.concatStr(b.lhs, l), try self.concatStr(b.rhs, r) }) },
        };
    }

    /// PERF-inlist fast path for an OR/AND node. On first sight the node is
    /// examined once (`buildInSet`) and the verdict cached by node pointer; a
    /// recognized IN/NOT-IN then probes the set O(1)/row. Anything else falls
    /// through to the ordinary `evalBinary` (byte-identical to before).
    fn evalOrAnd(self: *Evaluator, e: *const ast.Expr, b: ast.Binary) Error!Value {
        const gop = try self.in_sets.getOrPut(self.stateArena(), e);
        if (!gop.found_existing) gop.value_ptr.* = try self.buildInSet(e, b);
        const is = gop.value_ptr.* orelse return self.evalBinary(b);
        const member = switch (is.set) {
            .num => |set| blk: {
                // Numeric literals coerce a character variable as the OR-chain does.
                const x = try self.toNum(self.pdv.get(is.var_name) orelse Value.missing);
                if (std.math.isNan(x)) break :blk false;
                const k: f64 = if (x == 0) 0 else x; // -0.0 compares equal to +0.0
                break :blk set.contains(@as(u64, @bitCast(k)));
            },
            .str => |set| blk: {
                const v = try self.evalVariable(is.var_name);
                // A numeric lhs uses numeric coercion for each literal. Preserve
                // those comparisons and their diagnostics through the original tree.
                if (v != .str) return self.evalBinary(b);
                break :blk set.contains(std.mem.trimEnd(u8, v.str, " "));
            },
        };
        return boolVal(if (is.negated) !member else member);
    }

    /// Recognize a left-leaning `x=v1 or … or x=vK` (IN) or `x<>v1 and … and x<>vK`
    /// (NOT IN) where `x` is one variable and the literals are homogeneous
    /// finite numerics or strings (K ≥ IN_SET_MIN). Other shapes keep the tree.
    fn buildInSet(self: *Evaluator, e: *const ast.Expr, b: ast.Binary) Error!?InSet {
        const negated = b.op == .@"and";
        const want: ast.BinOp = if (negated) .ne else .eq;
        var var_name: ?[]const u8 = null;
        var vals: std.ArrayList(Value) = .empty; // temp; the set is what we keep
        var char_mode: ?bool = null;
        var node: *const ast.Expr = e;
        // walk the left spine: each rhs is one comparison element
        while (node.* == .binary and node.binary.op == b.op) {
            if (!try collectInElem(node.binary.rhs, want, &var_name, &char_mode, &vals, self.arena)) return null;
            node = node.binary.lhs;
        }
        if (!try collectInElem(node, want, &var_name, &char_mode, &vals, self.arena)) return null; // leftmost element
        if (vals.items.len < IN_SET_MIN) return null;
        const sa = self.stateArena();
        if (char_mode.?) {
            var set: std.StringHashMapUnmanaged(void) = .empty;
            for (vals.items) |v| try set.put(sa, std.mem.trimEnd(u8, v.str, " "), {});
            return .{ .negated = negated, .var_name = var_name.?, .set = .{ .str = set } };
        }
        var set: std.AutoHashMapUnmanaged(u64, void) = .empty;
        for (vals.items) |v| {
            const k: f64 = if (v.num == 0) 0 else v.num;
            try set.put(sa, @as(u64, @bitCast(k)), {});
        }
        return .{ .negated = negated, .var_name = var_name.?, .set = .{ .num = set } };
    }

    /// The name-taking `…x` twin of a V-metadata function, or null if `name`
    /// isn't in the family. Mirrors parser.zig `vMetaX`, plus VTYPE/VLENGTH
    /// (whose bare-variable forms are handled elsewhere but whose array-element
    /// form routes here). Kept local: eval.zig must not import the parser.
    fn vMetaTwin(name: []const u8) ?[]const u8 {
        const eqi = std.ascii.eqlIgnoreCase;
        if (eqi(name, "vname")) return "vnamex";
        if (eqi(name, "vtype")) return "vtypex";
        if (eqi(name, "vlabel")) return "vlabelx";
        if (eqi(name, "vlength")) return "vlengthx";
        if (eqi(name, "vvalue")) return "vvaluex";
        if (eqi(name, "vformat")) return "vformatx";
        if (eqi(name, "vformatn")) return "vformatnx";
        if (eqi(name, "vformatw")) return "vformatwx";
        if (eqi(name, "vformatd")) return "vformatdx";
        if (eqi(name, "vinformat")) return "vinformatx";
        if (eqi(name, "vinformatn")) return "vinformatnx";
        if (eqi(name, "vinformatw")) return "vinformatwx";
        if (eqi(name, "vinformatd")) return "vinformatdx";
        return null;
    }

    fn evalCall(self: *Evaluator, site: *const ast.Expr, c: ast.Call) Error!Value {
        const literal_prxparse = std.ascii.eqlIgnoreCase(c.name, "prxparse") and
            c.args.len == 1 and c.args[0] == .str;
        if (literal_prxparse) if (self.prx_literal_ids.get(site)) |id| {
            prx.reuse(id);
            return .{ .num = @floatFromInt(id) };
        };
        // __dimchk — synthetic node the parser emits for a MULTI-dimensional array
        // reference (parser_expr.arraySubscript). SAS 9.4 checks EACH subscript
        // against ITS dimension's bounds BEFORE folding to a flat index; without
        // this, a per-dimension OOR (`a{3,1}` / `a{1,3}` on a{2,2}) silently carries
        // into a valid-but-WRONG flat slot — reads/writes the wrong element with no
        // error (BUG-arraymultidimoor, data corruption). Args: [0]=name, [1]=line,
        // then per dimension a triple (idx_expr, lo, size). Each subscript is
        // truncated (@floor) to an integer like the 1-D path, then bounds-checked;
        // an out-of-range one fails loud via the SAME path as the flat-index guard
        // (subscriptOor / BUG-arrayoorerror). Returns the 1-based row-major flat index.
        if (std.ascii.eqlIgnoreCase(c.name, "__dimchk")) {
            const name = c.args[0].str;
            const line: usize = @intFromFloat(c.args[1].num);
            const ndims = (c.args.len - 2) / 3;
            var flat: f64 = 1; // 1-based: elements[flat-1]
            var m: usize = 0;
            while (m < ndims) : (m += 1) {
                const base = 2 + m * 3;
                const idx = @floor(try self.toNum(try self.eval(&c.args[base])));
                const lo = c.args[base + 1].num;
                const size = c.args[base + 2].num;
                if (std.math.isNan(idx) or idx < lo or idx > lo + size - 1)
                    return self.subscriptOor(idx, name, line);
                var mult: f64 = 1; // Π sizes of the dimensions after m (SAS row-major)
                var k = m + 1;
                while (k < ndims) : (k += 1) mult *= c.args[2 + k * 3 + 2].num;
                flat += (idx - lo) * mult;
            }
            return .{ .num = flat };
        }
        // dim/hbound/lbound of a SPECIAL-LIST array (`array v{*} _numeric_;`): the
        // parser can't count members at parse time, so it left the array-name arg as
        // an `array_ref` carrying its `special` kind. Count the matching PDV vars now
        // (GH#48). A named array was const-folded to a number and never reaches here.
        if (c.args.len >= 1 and c.args[0] == .array_ref) if (c.args[0].array_ref.special) |k| {
            const eqi = std.ascii.eqlIgnoreCase;
            if (eqi(c.name, "dim") or eqi(c.name, "hbound") or eqi(c.name, "lbound")) {
                // STAT-ARRAYLIST-001: SAS 9.4 accepts a zero-member special-list
                // array (WARNING "Defining an array with zero elements." at the
                // ARRAY statement, dim 0) — the declare walk warns; no ERROR here.
                const names = try specialArrayMembers(self.arena, self.pdv, c.args[0].array_ref.name, k);
                return if (eqi(c.name, "lbound")) .{ .num = 1 } else .{ .num = @floatFromInt(names.len) };
            }
        };
        // V-meta family on an ARRAY ELEMENT: vname(ch[i]), vtype(ch[i]), … .
        // parser.rewriteVMeta only rewrites the bare `vfunc(NAME)` form; a
        // dynamic subscript (`[i]`) never matches, so resolve the element's
        // backing variable name here — `ar.elements` is the parse-time member
        // list — and dispatch to the name-taking `…x` twin (mirrors BUG-vlength).
        if (c.args.len == 1 and c.args[0] == .array_ref) {
            if (vMetaTwin(c.name)) |twin| {
                const ar = c.args[0].array_ref;
                // STAT-ARRAYLIST-001: a special-list array's members live in the
                // PDV's frozen list, not `ar.elements` (empty) — vname(nn{i})
                // raised a false out-of-range ERROR.
                const elems = if (ar.special) |k| try specialArrayMembers(self.arena, self.pdv, ar.name, k) else ar.elements;
                const x = try self.toNum(try self.eval(ar.index));
                const xf = @floor(x);
                if (std.math.isNan(x)) return Value.missing;
                if (xf < 1 or xf > @as(f64, @floatFromInt(elems.len)))
                    return self.subscriptOor(xf, ar.name, ar.line);
                const idx: usize = @intFromFloat(xf);
                if (self.call_fn) |f| {
                    var a1: [1]Value = .{.{ .str = elems[idx - 1] }};
                    return f(self, twin, &a1);
                }
            }
        }
        // VLENGTH(var): the storage (declared) length, distinct from the value width
        // — only resolvable from the variable itself, not its (evaluated) value, so
        // handle a bare-variable argument here where the PDV is in reach
        // (BUG-vlength). A non-variable arg falls through to VLENGTH-of-a-value.
        if (std.ascii.eqlIgnoreCase(c.name, "vlength") and c.args.len == 1 and c.args[0] == .variable) {
            if (self.pdv.indexOf(c.args[0].variable)) |i| {
                const v = self.pdv.vars.items[i];
                // a declared numeric LENGTH<8 (3..7) is the storage length; else 8 (GH#59)
                if (v.type == .num) return .{ .num = if (v.numlen >= 3 and v.numlen < 8) @floatFromInt(v.numlen) else 8 };
                if (v.len > 0) return .{ .num = @floatFromInt(v.len) };
                // a char variable created by a computed assignment (`z = substr(c,1,3);`)
                // reports its data-set length, not the value's width
                if (v.type == .char and v.desc_len > 0) return .{ .num = @floatFromInt(v.desc_len) };
            }
        }
        // LENGTHC(var): the DECLARED char width incl. trailing blanks (GAP-lengthc-declared).
        // opensas stores char values UNPADDED (EPIC-charfixedwidth deferred), so read the
        // declared width from the variable directly — same bare-var precedent as VLENGTH.
        // A non-var arg, or a var with no declared LENGTH (len==0), falls through to the
        // value-based lengthc (counts the value's bytes). LENGTH/LENGTHN (used/trimmed) unaffected.
        // GAP-pdvpadmore: LENGTHM of a variable is the same number (10 for $10).
        if ((std.ascii.eqlIgnoreCase(c.name, "lengthc") or std.ascii.eqlIgnoreCase(c.name, "lengthm")) and c.args.len == 1 and c.args[0] == .variable) {
            if (self.pdv.indexOf(c.args[0].variable)) |i| {
                const v = self.pdv.vars.items[i];
                if (v.type == .char and v.len > 0) return .{ .num = @floatFromInt(v.len) };
                // BUG-pdvpadlen: a computed char variable (`a = substr(v,2,5);`) has
                // no PDV len but the compiler-inferred descriptor length; its value
                // is blank-padded to that length in SAS, so LENGTHC reports it.
                if (v.type == .char and v.desc_len > 0) return .{ .num = @floatFromInt(v.desc_len) };
            }
        }
        // GAP-pdvpadmore: an ARRAY ELEMENT is a variable too: `lengthc(t{i})` is the
        // member's length (`array t{3} $5`: 5; `$12 _temporary_`: 12, SAS 9.4 runs).
        if ((std.ascii.eqlIgnoreCase(c.name, "lengthc") or std.ascii.eqlIgnoreCase(c.name, "lengthm")) and c.args.len == 1 and c.args[0] == .array_ref) {
            const v = try self.evalPadded(&c.args[0]);
            if (v == .str) return .{ .num = @floatFromInt(v.str.len) };
        }
        // `of x:` evaluated AS the call (a CALL statement's args are evaluated
        // one by one, never through the loop below): valid SAS there too
        // (funcref printed p.6) but only the function-arg path expands it —
        // loud GAP (rc 2), never a fabricated missing.
        // STAT-NAMERANGE-001: `of a--b` evaluated as the call itself (a CALL
        // routine's argument, or a statement the declare walk did not freeze)
        // has no resolved member list — loud gap, never the whole PDV.
        if (std.ascii.eqlIgnoreCase(c.name, "__ofrange")) {
            diag.markGap();
            return self.diags.fail(error.ExecError, 0, "an OF name range list is not supported by opensas in this position", .{});
        }
        if (std.ascii.eqlIgnoreCase(c.name, "__ofprefix")) {
            diag.markGap();
            return self.diags.fail(error.ExecError, 0, "the name: prefix form of var_list is only supported in function arguments", .{});
        }
        // `of _numeric_ / _all_ / _character_` — the parser leaves the special
        // list name; expand it here to the current PDV's matching variables (the
        // runtime list can't be known at parse time). Skip automatic/helper vars.
        var argv: std.ArrayList(Value) = .empty;
        // BUG-prxmatchpad (GH#28): the SUBJECT of a PRX function — prxmatch(rx,
        // subject), prxchange(rx, times, subject), prxposn(rx, n, source) — is a
        // bare char VARIABLE read PADDED to its declared length: fixed-width
        // storage again, the exact rule `concatStr` applies to `||` operands
        // (BUG-concatnopad; Language Reference: Concepts p.49). functions.zig sees
        // only evaluated Values (a `.str` carries no variable name), so — like
        // VLENGTH/LENGTHC above — the bare-var case must be caught here where the
        // raw AST is still in hand. Live SAS 9.4: `length s $8; s="abc";`
        // prxmatch('/abc$/', s) is 0 (subject "abc"+5 blanks, `$` fails) while a
        // literal subject still matches — the PRX engine was never at fault, the
        // subject just arrived unpadded. Only a declared char VARIABLE diverts;
        // literals, computed expressions (trim(s) et al.) and len==0 vars fall
        // through unpadded — the documented LENGTHC fallthrough. Storage stays
        // unpadded (EPIC-charfixedwidth); CALL PRXCHANGE/PRXPOSN are exec.zig's
        // separate lineage and keep their current reads.
        const prx_subject: ?usize = blk: {
            const eqi = std.ascii.eqlIgnoreCase;
            if (eqi(c.name, "prxmatch") and c.args.len == 2) break :blk 1;
            if (eqi(c.name, "prxchange") and c.args.len == 3) break :blk 2;
            if (eqi(c.name, "prxposn") and c.args.len == 3) break :blk 2;
            break :blk null;
        };
        for (c.args, 0..) |*arg, ai| {
            // `of x:` (Language Reference: Concepts printed p.70 Table 4.5) — arrives as a synthetic
            // `__ofprefix("x")` argument (parser.expandOf, the `__dimchk`
            // pattern); expand the prefix against the live PDV here, the same
            // deferral and the same automatic/helper exemption as the special
            // lists beside it. Empty match: Table 4.5 settles only the matching
            // rule, so D-002 + the "special list matched no variables" precedent
            // above decide — a loud ERROR (rc 1: a typo'd prefix is the user's),
            // never a silent zero-argument call.
            if (arg.* == .call and std.ascii.eqlIgnoreCase(arg.call.name, "__ofprefix") and
                arg.call.args.len == 1 and arg.call.args[0] == .str)
            {
                const pfx = arg.call.args[0].str;
                var matched = false;
                for (self.pdv.vars.items) |v| {
                    if (isAutoVar(v.name)) continue;
                    if (std.ascii.startsWithIgnoreCase(v.name, pfx)) {
                        try argv.append(self.arena, v.value);
                        matched = true;
                    }
                }
                if (!matched) {
                    try self.diags.report(.err, 0, "OF variable list: the name prefix '{s}' matched no variables", .{pfx});
                    return Value.missing;
                }
                continue;
            }
            if (arg.* == .call and std.ascii.eqlIgnoreCase(arg.call.name, "__ofrange")) {
                // STAT-NAMERANGE-001: the members the declare walk froze at
                // this statement; unfrozen -> loud gap (never a guessed set).
                const names = self.pdv.frozen_of.get(@intFromPtr(arg)) orelse {
                    diag.markGap();
                    return self.diags.fail(error.ExecError, 0, "an OF name range list is not supported by opensas in this statement", .{});
                };
                for (names) |n| try argv.append(self.arena, self.pdv.get(n) orelse Value.missing);
                continue;
            }
            if (arg.* == .variable) if (specialList(arg.variable)) |kind| {
                // STAT-ARRAYLIST-001: the declare walk froze the variables
                // defined before this statement (its own target included).
                if (self.pdv.frozen_of.get(@intFromPtr(arg))) |names| {
                    for (names) |n| try argv.append(self.arena, self.pdv.get(n) orelse Value.missing);
                    continue;
                }
                for (self.pdv.vars.items) |v| {
                    if (isAutoVar(v.name)) continue;
                    const num = v.type == .num;
                    if (kind == .all or (kind == .numeric and num) or (kind == .character and !num))
                        try argv.append(self.arena, v.value);
                }
                continue;
            };
            // BUG-prxmatchpad: this arg is the SUBJECT slot of a PRX call and a
            // bare char variable with a declared LENGTH — contribute its value
            // padded to that width (concatStr's rule). Anything else — literal,
            // expression, numeric var, undeclared-width var — takes the ordinary
            // path below unchanged.
            if (prx_subject) |si| if (ai == si and arg.* == .variable) {
                if (self.pdv.indexOf(arg.variable)) |vi| {
                    const vr = self.pdv.vars.items[vi];
                    if (vr.type == .char and padWidth(vr) > 0) {
                        try argv.append(self.arena, .{ .str = try self.concatStr(arg, try self.eval(arg)) });
                        continue;
                    }
                }
            };
            // BUG-substrpadded: the SOURCE of SUBSTR / SUBSTRN is the variable's
            // full declared width, trailing blanks included — `length c $10;
            // c='ab'; substr(c,1,3)` is valid in SAS ('ab '), and its position and
            // length checks run against 10, not the 2 stored bytes.
            if (ai == 0 and (std.ascii.eqlIgnoreCase(c.name, "substr") or std.ascii.eqlIgnoreCase(c.name, "substrn") or
                std.ascii.eqlIgnoreCase(c.name, "ksubstr") or std.ascii.eqlIgnoreCase(c.name, "ksubstrb")))
            {
                try argv.append(self.arena, try self.evalPadded(arg));
                continue;
            }
            // BUG-searchblanks: INDEX / FIND / FINDW / VERIFY see a bare char
            // variable at its full declared width (`index(s,"t ")` on $6 'cat'
            // is 3; `verify(w,'abc')` on $10 'abc' is 4), and so does a variable
            // search argument (SAS does not trim it: needle 't' held in $4 is
            // 't   '). Literals and computed values keep their own width, so
            // `index("cat","t ")` stays 0.
            if (paddedSearchArg(c.name, ai) or paddedSourceArg(c, ai)) {
                try argv.append(self.arena, try self.evalPadded(arg));
                continue;
            }
            try argv.append(self.arena, try self.eval(arg));
        }
        // BUG-indexblank: searching FOR blanks sees the trailing blanks of a
        // declared-width variable (char values are stored unpadded), so a
        // blank-only search argument pads the source, and itself, to width.
        if (blankSearchArg(c.name)) |si| if (si < c.args.len and argv.items.len == c.args.len) {
            const needle = argv.items[si];
            if (needle == .str and std.mem.trimEnd(u8, needle.str, " ").len == 0 and
                (needle.str.len > 0 or c.args[si] == .variable))
            {
                for ([_]usize{ 0, si }) |ai| if (argv.items[ai] == .str) {
                    argv.items[ai] = .{ .str = try self.concatStr(&c.args[ai], argv.items[ai]) };
                };
            }
        };
        if (self.call_fn) |f| {
            const replay = if (argv.items.len == c.args.len) try self.freezeOnce(@intFromPtr(c.name.ptr), c.name, argv.items) else false;
            const saved_replay = self.o_replay;
            self.o_replay = replay;
            defer self.o_replay = saved_replay;
            // Set only now: the arguments' own calls have already run.
            const saved_site = self.fn_site;
            self.fn_site = .{ .line = c.line, .col = c.col, .exprs = if (argv.items.len == c.args.len) c.args else &.{}, .args = argv.items };
            defer self.fn_site = saved_site;
            const result = try f(self, c.name, argv.items);
            if (literal_prxparse and result == .num and !result.isMissing())
                try self.prx_literal_ids.put(self.stateArena(), site, @intFromFloat(result.num));
            // GAP-pdvpadmore: LAGn(var) returns a value of the variable's length
            // (`lengthc(lag(w))` on $10 is 10, also for the blank first row).
            if (result == .str and c.args.len == 1 and c.args[0] == .variable and paddedResultFn(c.name)) {
                if (self.pdv.indexOf(c.args[0].variable)) |vi| {
                    const vr = self.pdv.vars.items[vi];
                    const w = padWidth(vr);
                    if (vr.type == .char and vr.format == null and result.str.len < w) {
                        const out = try self.arena.alloc(u8, w);
                        @memcpy(out[0..result.str.len], result.str);
                        @memset(out[result.str.len..], ' ');
                        return .{ .str = out };
                    }
                }
            }
            return result;
        }
        try self.diags.report(.err, 0, "function {s}() is not supported yet", .{c.name});
        return Value.missing;
    }

    // ── arithmetic (missing propagates) ──────────────────────────────────
    fn arith(self: *Evaluator, op: ast.BinOp, lv: Value, rv: Value) Error!Value {
        const x = try self.toNum(lv);
        const y = try self.toNum(rv);
        if (std.math.isNan(x) or std.math.isNan(y)) {
            // GAP-missgennote: arithmetic on a missing operand yields missing AND
            // logs SAS's note (Language Reference: Concepts p.110, Ex. 5.1). Fires too when the missing
            // came from an invalid char→num coercion just above — uniform rule:
            // an operand was missing, so the result is. Div-by-zero never reaches
            // here (its own note); comparisons don't route through arith.
            // ponytail: no "(N times) at (Line):(Column)" aggregation — one plain
            // NOTE per occurrence, like the GH#74 conversion notes.
            self.note("Missing values were generated as a result of performing an operation on missing values.", .{});
            return Value.missing;
        }
        const r = switch (op) {
            .add => x + y,
            .sub => x - y,
            .mul => x * y,
            .div => blk: {
                if (y == 0) {
                    // NOTE-invalidnumdataloc (GH#78): no "at line N column M"
                    // tail — AST expressions carry no source span, so the only
                    // printable position was a frozen 0/0 literal, which reads
                    // as a bug. An omitted position is honest; 0/0 was not.
                    self.note("Division by zero detected.", .{});
                    try self.setError();
                    return Value.missing; // reported here — not the NaN path below
                }
                break :blk x / y;
            },
            .pow => std.math.pow(f64, x, y), // neg base ^ fractional → NaN → missing
            else => unreachable,
        };
        // Overflow (±inf) and invalid (NaN) both collapse to SAS missing.
        // NOTE-overflownonote (tick183): overflow NOTES on the way to missing
        // — the same math-domain NOTE functions.zig's domErr emits — matching
        // the div-by-zero path just above (was the only silent numeric-error
        // path).
        if (std.math.isInf(r)) {
            self.note("{s}: argument out of domain (result set to missing)", .{@tagName(op)});
            return Value.missing;
        }
        // BUG-powdomainnote: an invalid pow (negative base ^ fractional
        // exponent → NaN) was the last SILENT domain error in this evaluator —
        // sqrt(-1)/log(-1) (functions.zig domErr), MOD-by-zero and
        // divide-by-zero all NOTE + set _ERROR_ on the same class. Match the
        // siblings exactly: same wording, _ERROR_=1, missing, keep going.
        if (std.math.isNan(r)) {
            self.note("{s}: argument out of domain (result set to missing)", .{@tagName(op)});
            try self.setError();
            return Value.missing;
        }
        return .{ .num = r };
    }

    // ── comparison (missing is lowest; never propagates) ─────────────────
    fn cmp(self: *Evaluator, a: Value, b: Value) Error!std.math.Order {
        // Two chars compare as blank-padded strings; anything else is numeric,
        // coercing a char operand to a number (SAS char-vs-num rule).
        if (a == .str and b == .str) return cmpStr(a.str, b.str);
        return cmpNum(try self.toNum(a), try self.toNum(b));
    }

    /// SAS automatic `_ERROR_`: an invalid char→num conversion or a division by
    /// zero inside an EXPRESSION sets it to 1, live in-step (Language Reference: Concepts p.110/111),
    /// exactly as the INPUT path in pdv.zig does (CHARNUM-errorvar) — without
    /// it the validation idiom `if _error_ then …` silently never fires
    /// (BUG-exprnoerrorvar). Plain PDV var; the executor resets it per iteration.
    /// pub: functions.zig routes its invalid-argument NOTEs through this same
    /// setter (MISC-fnseterror) — one _ERROR_ path for exprs and functions.
    pub fn setError(self: *Evaluator) Error!void {
        try self.pdv.set("_error_", .{ .num = 1 });
    }

    // ── coercions ────────────────────────────────────────────────────────
    fn toNum(self: *Evaluator, v: Value) Error!f64 {
        return switch (v) {
            .num => |x| x,
            .str => |s| {
                const trimmed = std.mem.trim(u8, s, " ");
                if (trimmed.len == 0) return std.math.nan(f64); // blank char → missing
                // A quoted special-missing token ('.K') coerces via the w. informat
                // to that special missing, not plain missing — so `x=.K` matches
                // `x='.K'` (GH#58). Try this before parseFloat; no invalid-value NOTE.
                if (Value.parseSpecialMissing(trimmed)) |sm| return sm.num;
                // SAS logs a NOTE on EVERY implicit char→num conversion (GH#74),
                // matching the char→num ASSIGNMENT note in pdv.zig (GH#9). Line 0
                // — AST nodes carry no source span (see `note` below).
                self.note("Character values have been converted to numeric values at the places given by: (Line):(Column).", .{});
                return pdv_mod.sasParseFloat(trimmed) orelse {
                    // Rejected by SAS's `w.` informat (unparsable, or a Zig-only
                    // syntax like 0x1F / 1_000): SAS emits BOTH the converted note
                    // (above) and this invalid-data note (matches pdv.zig's pair),
                    // and flags _ERROR_=1. Real SAS tails it "at line N column M."
                    // (Language Reference: Concepts Example Code 4.1 logs the sibling "Invalid character
                    // data … at line 53 column 7."), but no expression span exists
                    // here to fill N/M — GH#78: omit the position rather than print
                    // a frozen "line 0 column 0" (NOTE-invalidnumdataloc).
                    self.note("Invalid numeric data, '{s}'.", .{s});
                    try self.setError();
                    return std.math.nan(f64);
                };
            },
        };
    }

    /// `||` operand text: a bare char VARIABLE contributes its value PADDED to
    /// its declared length — fixed-length char vars carry their trailing blanks
    /// into concatenation (Language Reference: Concepts p.49: that is exactly why TRIM is needed;
    /// BUG-concatnopad). A literal/expression keeps its own width; a numeric
    /// converts BEST12 right-justified (BUG-numcharwidth, via toStr). The PDV
    /// truncates stored values to the declared length on assignment, so only
    /// padding is needed here, never truncation. ponytail: array ELEMENTS of a
    /// char array arrive as `.array_ref` (value only) and stay unpadded —
    /// resolve-and-pad them too if a fixture ever needs it.
    /// BUG-substrpadded: the value of a bare char VARIABLE or ARRAY ELEMENT read
    /// padded to its declared length — what SAS's fixed-width storage hands a
    /// function. Anything else (literal, computed expression, numeric, a var
    /// with no declared length) evaluates unchanged.
    pub fn evalPadded(self: *Evaluator, e: *const ast.Expr) Error!Value {
        const name, const v = switch (e.*) {
            .variable => |n| .{ n, try self.evalVariable(n) },
            .array_ref => |ar| blk: {
                const n = try self.arrayElemName(ar);
                break :blk .{ n, self.pdv.get(n) orelse Value.missing };
            },
            else => return self.eval(e),
        };
        const s = switch (v) {
            .str => |s| s,
            .num => return v,
        };
        const i = self.pdv.indexOf(name) orelse return v;
        const vr = self.pdv.vars.items[i];
        const w = padWidth(vr);
        if (vr.type != .char or w == 0 or s.len >= w) return v;
        const out = try self.arena.alloc(u8, w);
        @memcpy(out[0..s.len], s);
        @memset(out[s.len..], ' ');
        return .{ .str = out };
    }

    /// Argument slots of a search function that read a variable at full width.
    fn paddedSearchArg(name: []const u8, ai: usize) bool {
        const eqi = std.ascii.eqlIgnoreCase;
        // GAP-searchpadmore: INDEXC / FINDC / COUNT / COUNTC read a bare variable at
        // full width too (`count(w,' ')` on $10 'abcd' is 6, `countc(w,'cd ')` is 8),
        // and CAT keeps every variable argument at full width (`cat(w,'|')` is
        // 11 bytes; CATS / CATT / CATX trim, so they are left alone).
        if (eqi(name, "index") or eqi(name, "find") or eqi(name, "indexc") or
            eqi(name, "findc") or eqi(name, "count") or eqi(name, "countc")) return ai <= 1;
        if (eqi(name, "findw")) return true; // string, word and the delimiter list (a number is unchanged)
        // GAP-findwmore: SCAN and COUNTW read their string at full width too, so
        // the trailing blanks of a variable are a word of their own when blank
        // is no delimiter (SAS 9.4: `length x $10; x='a,b,';` gives
        // countw(x,',') = 3 and a blank scan(x,-1,',')).
        // GAP-findwrest: and a delimiter list held in a variable is its full
        // width, so a list shorter than its variable makes blank a delimiter
        // (SAS 9.4: `length dl $5; dl=',';` gives scan('a b,c d',1,dl) = `a`).
        if (eqi(name, "scan")) return ai == 0 or ai == 2;
        if (eqi(name, "countw")) return ai <= 1;
        if (eqi(name, "compress")) return ai == 1;
        if (eqi(name, "indexw")) return ai == 2;
        return eqi(name, "verify") or eqi(name, "cat");
    }

    /// The `o` modifier (see `o_frozen`). `argv` is the evaluated argument list of
    /// the call at `site`: a frozen site gets its character-list and modifier
    /// arguments replaced by the kept ones (returns true); a call whose modifiers
    /// hold `o` freezes them. COUNT takes `o` too but has nothing to keep: its
    /// arguments are read again at every call (measured on SAS 9.4).
    pub fn freezeOnce(self: *Evaluator, site: usize, name: []const u8, argv: []Value) Error!bool {
        const eqi = std.ascii.eqlIgnoreCase;
        // (first frozen slot, modifier slot); FINDC and FINDW take a start
        // position among the optional arguments, so their modifier slot is found
        // by type below.
        const Slots = struct { first: usize, mods: ?usize };
        const slots: Slots = if (eqi(name, "countc") or eqi(name, "countw") or eqi(name, "compress"))
            .{ .first = 1, .mods = 2 }
        else if (eqi(name, "scan"))
            .{ .first = 2, .mods = 3 }
        else if (eqi(name, "findc"))
            .{ .first = 1, .mods = null }
        else if (eqi(name, "findw"))
            .{ .first = 2, .mods = null }
        else
            return false;
        if (argv.len <= slots.first) return false;
        const map = o_statement orelse &self.o_frozen;
        if (map.get(site)) |kept| {
            for (kept, 0..) |k, i| if (k) |text| {
                if (i < argv.len and argv[i] == .str) argv[i] = .{ .str = text };
            };
            return true;
        }
        var mods: ?[]const u8 = null;
        if (slots.mods) |mi| {
            if (mi < argv.len and argv[mi] == .str) mods = argv[mi].str;
        } else if (eqi(name, "findc")) {
            for (argv[2..]) |a| if (a == .str and std.mem.indexOfAny(u8, a.str, "oO") != null) {
                mods = a.str;
            };
        } else {
            // FINDW: the second character argument after the word.
            var nstr: usize = 0;
            for (argv[2..]) |a| if (a == .str) {
                nstr += 1;
                if (nstr == 2) mods = a.str;
            };
        }
        if (mods == null or std.mem.indexOfAny(u8, mods.?, "oO") == null) return false;
        const sa = if (o_statement != null) o_statement_arena else self.stateArena();
        const kept = try sa.alloc(?[]const u8, argv.len);
        for (argv, 0..) |a, i| kept[i] = if (i >= slots.first and a == .str) try sa.dupe(u8, a.str) else null;
        try map.put(sa, site, kept);
        return false;
    }

    /// GAP-pdvpadmore: argument slots of functions that read a bare character
    /// variable (or array element) at its full length, because in SAS the value
    /// IS blank-padded and these functions keep or see the trailing blanks. All
    /// measured on SAS 9.4 with `length w $10; w='abcd';`: upcase / lowcase /
    /// left / propcase give 10 bytes, right(w) is '      abcd',
    /// reverse(w) '      dcba', translate(w,'_',' ') and tranwrd(w,' ','_') are
    /// 'abcd______', compress(w,'a') is 9 bytes, compbl(w) 5, quote(w) 12,
    /// repeat(w,1) 20, scan(c,2,',') keeps the tail blanks, char(w,7) is a blank,
    /// md5(w) / sha256(w) hash all 10 bytes, urlencode(w) ends in six %20,
    /// input(w,$5.) is 5 bytes, notalpha(w) / anyspace(w) are 5, and
    /// ifc(1,w,'x') / coalescec(w,'x') / choosec(1,w,'x') return the 10 bytes.
    /// A nested call needs nothing more: `substr(upcase(w),2,7)` is 7 bytes
    /// because UPCASE already returned 10. TRIM / STRIP / CATS / SCAN with blank
    /// delimiters drop the blanks themselves, so they are not listed.
    fn paddedSourceArg(c: ast.Call, ai: usize) bool {
        const eqi = std.ascii.eqlIgnoreCase;
        const name = c.name;
        if (eqi(name, "coalescec")) return true;
        if (eqi(name, "ifc")) return ai >= 1;
        if (eqi(name, "choosec") or eqi(name, "catq")) return ai >= 1;
        if (eqi(name, "hashing") or eqi(name, "hashing_hex")) return ai == 1;
        // GAP-pdvpadrest: the target and the replacement of TRANWRD / TRANSTRN and
        // the character lists of TRANSLATE are read at full width too (SAS 9.4:
        // with fr $3 = 'b', tranwrd('abc b',fr,'x') finds nothing, the target is
        // `b` and two blanks).
        if (eqi(name, "tranwrd") or eqi(name, "transtrn") or eqi(name, "translate")) return true;
        if (ai != 0) return false;
        // INPUT / INPUTC: only a character informat reads the blanks as data
        if (eqi(name, "input")) return c.args.len == 2 and c.args[1] == .str and c.args[1].str.len > 0 and c.args[1].str[0] == '$';
        // PUT with $CHARw. / $HEXw.: `put(w,$char.)` is 10 bytes and `put(w,$hex.)`
        // 20 hex digits. Other character formats are left alone (a user format
        // looks the trimmed value up).
        if (eqi(name, "put")) {
            if (c.args.len != 2 or c.args[1] != .str) return false;
            const spec = c.args[1].str;
            // GAP-pdvpadrest: a width-less $UPCASE. / $QUOTE. takes the variable's
            // length (`put(w,$upcase.)` is 10 bytes, `put(w,$quote.)` 12).
            if (eqi(spec, "$upcase.") or eqi(spec, "$quote.")) return true;
            return (spec.len >= 5 and eqi(spec[0..5], "$char")) or (spec.len >= 4 and eqi(spec[0..4], "$hex"));
        }
        inline for (.{
            "upcase",    "lowcase",    "left",       "right",   "reverse", "propcase",
            "translate", "tranwrd",    "transtrn",   "compress", "compbl",  "quote",
            "repeat",    "scan",       "char",       "md5",     "sha256",  "dequote",
            "sha256hex", "urlencode",  "htmlencode", "inputc",  "kupcase", "klowcase",
            "kreverse",  "kverify",
        }) |f| if (eqi(name, f)) return true;
        // the ANY* / NOT* character-class searches
        if (name.len > 3 and (eqi(name[0..3], "any") or eqi(name[0..3], "not"))) {
            inline for (.{ "alpha", "alnum", "digit", "punct", "space", "upper", "lower", "xdigit", "graph", "print", "cntrl", "name", "first" }) |cls|
                if (eqi(name[3..], cls)) return true;
        }
        return false;
    }

    fn paddedResultFn(name: []const u8) bool {
        const eqi = std.ascii.eqlIgnoreCase;
        if (name.len >= 3 and eqi(name[0..3], "lag")) {
            for (name[3..]) |ch| if (!std.ascii.isDigit(ch)) return false;
            return true;
        }
        return false;
    }

    /// The argument slot holding what a character search function looks for.
    fn blankSearchArg(name: []const u8) ?usize {
        const first_after_source = [_][]const u8{ "index", "__contains", "indexc", "find", "findc", "findw", "count", "countc", "tranwrd", "transtrn" };
        for (first_after_source) |n| if (std.ascii.eqlIgnoreCase(name, n)) return 1;
        return if (std.ascii.eqlIgnoreCase(name, "translate")) 2 else null;
    }

    /// A character value at its variable's full length (see concatStr).
    pub fn paddedText(self: *Evaluator, e: *const ast.Expr, v: Value) Error![]const u8 {
        return self.concatStr(e, v);
    }

    fn concatStr(self: *Evaluator, e: *const ast.Expr, v: Value) Error![]const u8 {
        const s = try self.toStr(v);
        // GAP-pdvpadmore: an array element is a variable like any other
        // (`t{i}||'|'` with `array t{3} $5` is 6 bytes, SAS 9.4 run)
        const name = switch (e.*) {
            .variable => |n| n,
            .array_ref => |ar| if (v == .str) try self.arrayElemName(ar) else return s,
            else => return s,
        };
        const i = self.pdv.indexOf(name) orelse return s;
        const vr = self.pdv.vars.items[i];
        const w = padWidth(vr);
        if (vr.type != .char or w == 0 or s.len >= w) return s;
        const out = try self.arena.alloc(u8, w);
        @memcpy(out[0..s.len], s);
        @memset(out[s.len..], ' ');
        return out;
    }

    fn toStr(self: *Evaluator, v: Value) Error![]const u8 {
        return switch (v) {
            .str => |s| s,
            .num => |x| blk: {
                // SAS logs a NOTE on every implicit num→char conversion (GH#74),
                // same placeholder location as the char→num notes.
                self.note("Numeric values have been converted to character values at the places given by: (Line):(Column).", .{});
                // SAS num→char auto-conversion is BEST12. RIGHT-JUSTIFIED in a
                // 12-wide field (Language Reference: Concepts p.124): `n||"x"` → "           5x"
                // (BUG-numcharwidth). Missings keep their `.`/`.A`-`.Z` letter,
                // padded (ISS-specialmiss-tochar, via bestNumW inside numToChar).
                break :blk try pdv_mod.numToChar(self.arena, x, 12);
            },
        };
    }

    fn note(self: *Evaluator, comptime fmt: []const u8, args: anytype) void {
        // Best-effort: losing a NOTE under OOM is fine, the real error surfaces
        // at the next allocation. Line 0 — AST nodes carry no line yet.
        self.diags.report(.note, 0, fmt, args) catch {};
    }
};

/// BUG-pdvpadlen: the width SAS blank-pads a char variable to when a function
/// or `||` reads it: the declared LENGTH, else the compiler-inferred descriptor
/// length of a computed assignment (`a = substr(v,2,5)` is $8 and reads as 8
/// bytes). 0 = unknown width, value read as stored.
fn padWidth(vr: anytype) usize {
    return if (vr.len > 0) vr.len else vr.desc_len;
}

fn boolVal(b: bool) Value {
    return .{ .num = if (b) 1 else 0 };
}

const ListKind = enum { numeric, character, all };

/// The `of` special variable lists, or null for an ordinary name.
fn specialList(name: []const u8) ?ListKind {
    const eqi = std.ascii.eqlIgnoreCase;
    if (eqi(name, "_numeric_")) return .numeric;
    if (eqi(name, "_character_")) return .character;
    if (eqi(name, "_all_")) return .all;
    return null;
}

/// Automatic / helper variables a special list must skip (they aren't data vars).
pub fn isAutoVar(name: []const u8) bool {
    const eqi = std.ascii.eqlIgnoreCase;
    return eqi(name, "_n_") or eqi(name, "_error_") or eqi(name, "_setobs_") or
        std.ascii.startsWithIgnoreCase(name, "first.") or std.ascii.startsWithIgnoreCase(name, "last.");
}

/// Member variables of an ARRAY declared over a special list (`_numeric_` /
/// `_character_` / `_all_`), resolved against the live PDV in declaration order —
/// data vars only, auto/BY-flag helpers skipped. The set is a runtime fact, so
/// array_ref / array_assign / dim all resolve it here (GH#48; mirrors the
/// `of _character_` handling in evalCall).
/// ponytail: expands against the WHOLE PDV, like `of _numeric_` and PROC SORT's
/// special lists (#26). SAS's exact rule is "vars of that type defined BEFORE the
/// array statement", so a same-type loop index / temp declared later is also
/// swept in — harmless for the common `do i=1 to dim(v); v[i]=…` pattern (i is
/// last, its stray write is invisible). Upgrade to source-position filtering if a
/// program's dim()/binding depends on excluding later-declared vars.
/// STAT-ARRAYLIST-001: the members of special-list ARRAY `name` — the list the
/// executor's declare walk froze at the ARRAY statement (variables defined
/// before it), else (no walk ran: standalone evaluator use) the whole PDV.
pub fn specialArrayMembers(arena: std.mem.Allocator, pdv: *const pdv_mod.Pdv, name: []const u8, kind: ast.SpecialArr) Error![]const []const u8 {
    var buf: [64]u8 = undefined;
    if (name.len <= buf.len) if (pdv.frozen_arrays.get(std.ascii.lowerString(&buf, name))) |m| return m;
    return specialArrayNames(arena, pdv, kind);
}

pub fn specialArrayNames(arena: std.mem.Allocator, pdv: *const pdv_mod.Pdv, kind: ast.SpecialArr) Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (pdv.vars.items) |v| {
        if (isAutoVar(v.name)) continue;
        const num = v.type == .num;
        const match = switch (kind) { .all => true, .numeric => num, .character => !num };
        if (match) try out.append(arena, v.name);
    }
    return out.toOwnedSlice(arena);
}

/// PERF-inlist: one element of a candidate IN/NOT-IN chain. `node` must be a
/// `.binary` whose op is `want` (`.eq` for IN, `.ne` for NOT-IN), comparing a
/// bare `.variable` against a finite `.num` or `.str` literal. The variable
/// and literal type must agree across the chain; otherwise keep the OR-chain.
fn collectInElem(node: *const ast.Expr, want: ast.BinOp, var_name: *?[]const u8, char_mode: *?bool, vals: *std.ArrayList(Value), arena: std.mem.Allocator) Error!bool {
    if (node.* != .binary or node.binary.op != want) return false;
    const b = node.binary;
    var vname: []const u8 = undefined;
    var lit: Value = undefined;
    if (b.lhs.* == .variable and (b.rhs.* == .num or b.rhs.* == .str)) {
        vname = b.lhs.variable;
        lit = if (b.rhs.* == .num) .{ .num = b.rhs.num } else .{ .str = b.rhs.str };
    } else if (b.rhs.* == .variable and (b.lhs.* == .num or b.lhs.* == .str)) {
        vname = b.rhs.variable;
        lit = if (b.lhs.* == .num) .{ .num = b.lhs.num } else .{ .str = b.lhs.str };
    } else return false; // both-var, both-literal, or any other operand shape
    const is_char = lit == .str;
    if (!is_char and !std.math.isFinite(lit.num)) return false;
    if (char_mode.*) |prev| {
        if (prev != is_char) return false;
    } else char_mode.* = is_char;
    if (var_name.*) |prev| {
        if (!std.ascii.eqlIgnoreCase(prev, vname)) return false; // a second variable → not a single-var IN
    } else var_name.* = vname;
    try vals.append(arena, lit);
    return true;
}

fn cmpNum(a: f64, b: f64) std.math.Order {
    const am = std.math.isNan(a);
    const bm = std.math.isNan(b);
    // Missings sort below every real number; among themselves by SAS rank
    // (._ < . < .A < … < .Z), so special missings order and compare correctly.
    if (am and bm) return std.math.order(Value.missingRank(a), Value.missingRank(b));
    if (am) return .lt;
    if (bm) return .gt;
    if (a < b) return .lt;
    if (a > b) return .gt;
    return .eq;
}

fn cmpStr(a: []const u8, b: []const u8) std.math.Order {
    const n = @max(a.len, b.len);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const ca = if (i < a.len) a[i] else ' '; // shorter side padded with blanks
        const cb = if (i < b.len) b[i] else ' ';
        if (ca < cb) return .lt;
        if (ca > cb) return .gt;
    }
    return .eq;
}

// ── tests ────────────────────────────────────────────────────────────────

const t = std.testing;

/// Tiny arena-backed Expr builders so tests read like the SAS they model.
const B = struct {
    a: std.mem.Allocator,
    fn num(self: B, x: f64) *const ast.Expr {
        const e = self.a.create(ast.Expr) catch unreachable;
        e.* = .{ .num = x };
        return e;
    }
    fn str(self: B, s: []const u8) *const ast.Expr {
        const e = self.a.create(ast.Expr) catch unreachable;
        e.* = .{ .str = s };
        return e;
    }
    fn miss(self: B) *const ast.Expr {
        const e = self.a.create(ast.Expr) catch unreachable;
        e.* = .missing;
        return e;
    }
    fn vbl(self: B, name: []const u8) *const ast.Expr {
        const e = self.a.create(ast.Expr) catch unreachable;
        e.* = .{ .variable = name };
        return e;
    }
    fn bin(self: B, op: ast.BinOp, l: *const ast.Expr, r: *const ast.Expr) *const ast.Expr {
        const e = self.a.create(ast.Expr) catch unreachable;
        e.* = .{ .binary = .{ .op = op, .lhs = l, .rhs = r } };
        return e;
    }
    fn un(self: B, op: ast.UnOp, o: *const ast.Expr) *const ast.Expr {
        const e = self.a.create(ast.Expr) catch unreachable;
        e.* = .{ .unary = .{ .op = op, .operand = o } };
        return e;
    }
};

const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    pdv: pdv_mod.Pdv = undefined,
    diags: diag.Diagnostics = undefined,

    fn deinit(self: *Fixture) void {
        self.arena.deinit();
    }
    // Bind pdv/diags to the arena only once `self` is at its final address —
    // `arena.allocator()` captures `&self.arena`, so priming before the Fixture
    // stops moving would dangle.
    fn prime(self: *Fixture) void {
        const a = self.arena.allocator();
        self.pdv = pdv_mod.Pdv.init(a);
        self.diags = diag.Diagnostics.init(a);
    }
    fn ev(self: *Fixture) Evaluator {
        return .{ .arena = self.arena.allocator(), .pdv = &self.pdv, .diags = &self.diags };
    }
    fn b(self: *Fixture) B {
        return .{ .a = self.arena.allocator() };
    }
};

// ── typed constants ─────────────────────────────────────────────────────────
// Value conversions for the lexer's `'…'d/t/dt/b/x` literals. Each returns null
// on a malformed body (the lexer then keeps the plain string).
// BUG-date-literal-2digityear (D-002 silent-wrong): a 2-digit year in a
// date/datetime literal now expands through the shared YEARCUTOFF span
// (format.expandYear — default 1940, see format.year_cutoff), the same
// window the informat path already applies, so `'26oct02'd` and its informat
// twin read identically. The old "4-digit years only (no yearcutoff)"
// ponytail was not a decisions.md ruling and silently produced year-00NN
// dates at rc 0 — the worst failure class for clinical output — so removing
// it is deliberate.

fn cdIsDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

fn monthNum(abbr: []const u8) ?i64 {
    const names = [_][]const u8{ "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" };
    for (names, 0..) |m, i| if (std.ascii.eqlIgnoreCase(abbr, m)) return @intCast(i + 1);
    return null;
}

/// SAS day number of a calendar date (calendar.zig: the one SAS calendar).
const sasDate = @import("calendar.zig").sasDate;

/// `ddMMMyyyy` → SAS date (days since 1960-01-01).
pub fn dateConst(s: []const u8) ?f64 {
    const str = std.mem.trim(u8, s, " ");
    var i: usize = 0;
    while (i < str.len and cdIsDigit(str[i])) i += 1;
    if (i == 0 or i + 3 > str.len) return null;
    const day = std.fmt.parseInt(i64, str[0..i], 10) catch return null;
    const mon = monthNum(str[i .. i + 3]) orelse return null;
    const year = std.fmt.parseInt(i64, str[i + 3 ..], 10) catch return null;
    // BUG-date-literal-2digityear: a 2-digit year windows through the shared
    // YEARCUTOFF span (expandYear passes ≥100 through verbatim), matching the
    // informat readers — `'26oct02'd` is 26OCT2002, never year 2. A day that
    // does not exist ('30feb2020'd) or lies outside 01JAN1582..31DEC20000 is
    // not a date constant, as in SAS 9.4 M9 (ERROR).
    return @floatFromInt(format.sasDayChecked(format.expandYear(year), mon, day) orelse return null);
}

/// `HH:MM[:SS][ ]?(AM|PM)?` → seconds since midnight (a SAS time value).
pub fn timeConst(s: []const u8) ?f64 {
    var str = std.mem.trim(u8, s, " ");
    var add12 = false;
    var force0 = false;
    if (str.len >= 2 and std.ascii.eqlIgnoreCase(str[str.len - 2 ..], "pm")) {
        add12 = true;
        str = std.mem.trim(u8, str[0 .. str.len - 2], " ");
    } else if (str.len >= 2 and std.ascii.eqlIgnoreCase(str[str.len - 2 ..], "am")) {
        force0 = true;
        str = std.mem.trim(u8, str[0 .. str.len - 2], " ");
    }
    // A leading minus negates the whole time: `'-0:30't` is -1800 (SAS 9.4).
    const neg = str.len > 1 and str[0] == '-';
    if (neg) str = str[1..];
    var it = std.mem.splitScalar(u8, str, ':');
    var h = std.fmt.parseInt(i64, std.mem.trim(u8, it.next() orelse return null, " "), 10) catch return null;
    const m = std.fmt.parseInt(i64, std.mem.trim(u8, it.next() orelse "0", " "), 10) catch return null;
    const sec = std.fmt.parseFloat(f64, std.mem.trim(u8, it.next() orelse "0", " ")) catch return null;
    if (add12 and h < 12) h += 12;
    if (force0 and h == 12) h = 0;
    const v = @as(f64, @floatFromInt(h * 3600 + m * 60)) + sec;
    return if (neg) -v else v;
}

/// `ddMMMyyyy:HH:MM:SS` → SAS datetime (seconds since 1960-01-01 00:00).
pub fn datetimeConst(s: []const u8) ?f64 {
    const str = std.mem.trim(u8, s, " ");
    const c = std.mem.indexOfScalar(u8, str, ':') orelse return null;
    const d = dateConst(str[0..c]) orelse return null;
    const tm = timeConst(str[c + 1 ..]) orelse return null;
    return d * 86400 + tm;
}

/// Binary-digit string → its numeric value (`'1010'b` → 10).
pub fn bitConst(s: []const u8) ?f64 {
    var v: u64 = 0;
    for (s) |ch| {
        if (ch == ' ') continue;
        if (ch != '0' and ch != '1') return null;
        v = v * 2 + (ch - '0');
    }
    return @floatFromInt(v);
}

/// Hex-pair string → the raw bytes it encodes (`'534153'x` → "SAS").
pub fn hexConst(arena: std.mem.Allocator, s: []const u8) ?[]const u8 {
    if (s.len == 0 or s.len % 2 != 0) return null;
    const out = arena.alloc(u8, s.len / 2) catch return null;
    var k: usize = 0;
    while (k < s.len) : (k += 2) {
        const hi = std.fmt.charToDigit(s[k], 16) catch return null;
        const lo = std.fmt.charToDigit(s[k + 1], 16) catch return null;
        out[k / 2] = hi * 16 + lo;
    }
    return out;
}

test "typed-constant conversions (G-const)" {
    try t.expectEqual(@as(f64, 21915), dateConst("01JAN2020").?); // 01JAN2020
    try t.expectEqual(@as(f64, 49530), timeConst("13:45:30").?); // 13*3600+45*60+30
    try t.expectEqual(@as(f64, -1800), timeConst("-0:30").?); // the sign negates the whole time
    try t.expectEqual(@as(f64, -3600.5), timeConst("-1:00:00.5").?);
    try t.expectEqual(@as(f64, 77119), timeConst("9:25:19pm").?); // 21:25:19
    try t.expectEqual(@as(f64, 60), datetimeConst("01JAN1960:00:01:00").?);
    try t.expectEqual(@as(f64, 10), bitConst("1010").?);
    try t.expect(dateConst("nope") == null);
    // SAS 9.4 M9: ERROR, invalid date constant
    try t.expect(dateConst("30feb2020") == null and dateConst("31dec1581") == null and dateConst("01jan20001") == null);
    try t.expectEqual(@as(f64, -138061), dateConst("01jan1582").?);
    try t.expectEqual(@as(f64, 6589335), dateConst("31dec20000").?);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try t.expectEqualStrings("SAS", hexConst(arena.allocator(), "534153").?);
    try t.expect(hexConst(arena.allocator(), "5G") == null);
}

test "date/datetime literals window 2-digit years via YEARCUTOFF (BUG-date-literal-2digityear)" {
    // A 2-digit year lands in the 100-year span that begins with YEARCUTOFF
    // (default 1940 → [1940, 2039]); 4-digit verbatim.
    // Anchors: 26OCT2002 = 15639 (the doc's own example value), 26OCT1950 =
    // -3354, 26OCT2025 = 24040.
    defer format.setYearCutoff(1940); // isolation from other tests / the CLI
    try t.expectEqual(@as(f64, 15639), dateConst("26oct02").?); // 1902 < 1940 → 2002
    try t.expectEqual(@as(f64, -3354), dateConst("26oct50").?); // 1950
    try t.expectEqual(@as(f64, 24040), dateConst("26oct25").?); // 1925 < 1940 → 2025
    try t.expectEqual(dateConst("26oct2039").?, dateConst("26oct39").?); // span end → 2039
    try t.expectEqual(dateConst("26oct1940").?, dateConst("26oct40").?); // span start
    try t.expectEqual(@as(f64, 15639), dateConst("26oct2002").?); // 4-digit: verbatim
    try t.expectEqual(@as(f64, 15639 * 86400), datetimeConst("26oct02:00:00:00").?); // inherits
    try t.expectEqual(@as(f64, 60), datetimeConst("01JAN1960:00:01:00").?); // untouched
    // the doc's p.142 example: options yearcutoff=1950 → '26oct02'd = 15639
    format.setYearCutoff(1950);
    try t.expectEqual(@as(f64, 15639), dateConst("26oct02").?); // 1902 < 1950 → 2002
    try t.expectEqual(@as(f64, 32806), dateConst("26oct49").?); // 1949 < 1950 → 2049
    try t.expectEqual(@as(f64, -3354), dateConst("26oct50").?); // span start 1950
}

fn fixture() Fixture {
    // No allocator() call here — the returned value is moved by the caller.
    return .{ .arena = std.heap.ArenaAllocator.init(std.testing.allocator) };
}

test "arithmetic and precedence-free operator semantics" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // 2 + 3 * 4  (tree already shaped by the parser)
    const expr = b.bin(.add, b.num(2), b.bin(.mul, b.num(3), b.num(4)));
    try t.expectEqual(@as(f64, 14), (try e.eval(expr)).num);

    // 2 ** 3 = 8
    try t.expectEqual(@as(f64, 8), (try e.eval(b.bin(.pow, b.num(2), b.num(3)))).num);

    // unary minus
    try t.expectEqual(@as(f64, -5), (try e.eval(b.un(.neg, b.num(5)))).num);
}

test "missing propagates through arithmetic, div-by-zero and bad-pow give missing" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    try t.expect((try e.eval(b.bin(.add, b.miss(), b.num(1)))).isMissing()); // . + 1 = .
    try t.expect((try e.eval(b.bin(.div, b.num(1), b.num(0)))).isMissing()); // 1/0 = .
    try t.expect((try e.eval(b.bin(.pow, b.num(-1), b.num(0.5)))).isMissing()); // sqrt(-1) = .
    try t.expect(f.diags.count() > 0); // div-by-zero left a NOTE
}

test "NOTE-overflownonote: arithmetic overflow gives missing WITH a NOTE" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // 2**1024 overflows → missing + the math-domain NOTE (was silent).
    try t.expect((try e.eval(b.bin(.pow, b.num(2), b.num(1024)))).isMissing());
    // 1e308*10 overflows → same.
    try t.expect((try e.eval(b.bin(.mul, b.num(1e308), b.num(10)))).isMissing());
    try t.expectEqual(@as(usize, 2), f.diags.count());
    try t.expectEqualStrings("pow: argument out of domain (result set to missing)", f.diags.list.items[0].message);
    try t.expectEqualStrings("mul: argument out of domain (result set to missing)", f.diags.list.items[1].message);

    // normal ops: unchanged, no spurious NOTE.
    try t.expectEqual(@as(f64, 1024), (try e.eval(b.bin(.pow, b.num(2), b.num(10)))).num);
    try t.expectEqual(@as(f64, 3), (try e.eval(b.bin(.div, b.num(6), b.num(2)))).num);
    try t.expectEqual(@as(usize, 2), f.diags.count());

    // NaN (invalid pow) NOTES too now (BUG-powdomainnote — same wording as
    // domErr, _ERROR_=1); div-by-zero keeps its own NOTE.
    try t.expect((try e.eval(b.bin(.pow, b.num(-1), b.num(0.5)))).isMissing());
    try t.expectEqual(@as(usize, 3), f.diags.count());
    try t.expectEqualStrings("pow: argument out of domain (result set to missing)", f.diags.list.items[2].message);
    try t.expect((try e.eval(b.bin(.div, b.num(6), b.num(0)))).isMissing());
    try t.expectEqual(@as(usize, 4), f.diags.count());
    try t.expectEqualStrings("Division by zero detected.", f.diags.list.items[3].message);
}

test "BUG-powdomainnote: invalid pow NOTES + sets _ERROR_ like sqrt(-1)/MOD-by-zero" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // (-1)**0.5 → missing WITH the domain NOTE (was silent — the only domain
    // error class in this evaluator that said nothing).
    try t.expect((try e.eval(b.bin(.pow, b.num(-1), b.num(0.5)))).isMissing());
    try t.expectEqual(@as(usize, 1), f.diags.count());
    try t.expectEqualStrings("pow: argument out of domain (result set to missing)", f.diags.list.items[0].message);
    // _ERROR_ = 1, same as functions.zig domErr (sqrt/log/MOD-by-zero).
    try t.expectEqual(@as(f64, 1), (f.pdv.get("_error_") orelse unreachable).num);
    // a NOTE, not an ERROR — execution continues; a later valid pow is fine.
    try t.expect(!f.diags.hasErrors());
    try t.expectEqual(@as(f64, 8), (try e.eval(b.bin(.pow, b.num(2), b.num(3)))).num);
}

test "comparisons yield 1/0; missing is lowest, not propagated" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    try t.expectEqual(@as(f64, 1), (try e.eval(b.bin(.gt, b.num(5), b.num(3)))).num);
    try t.expectEqual(@as(f64, 0), (try e.eval(b.bin(.gt, b.num(3), b.num(5)))).num);
    // missing sorts below everything, and the result is a real 0/1
    try t.expectEqual(@as(f64, 1), (try e.eval(b.bin(.lt, b.miss(), b.num(5)))).num);
    try t.expectEqual(@as(f64, 1), (try e.eval(b.bin(.eq, b.miss(), b.miss()))).num);
    // blank-padded string equality: "abc" = "abc "
    try t.expectEqual(@as(f64, 1), (try e.eval(b.bin(.eq, b.str("abc"), b.str("abc ")))).num);
    try t.expectEqual(@as(f64, 1), (try e.eval(b.bin(.lt, b.str("abc"), b.str("abd")))).num);
}

test "PERF-inlistchar: character set recognition and mixed-list guard" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();
    const lhs = b.vbl("c");
    const literals = [_][]const u8{ "A", "B ", "C", "D", "E", "F", "G", "H" };
    var chain = b.bin(.eq, lhs, b.str(literals[0]));
    for (literals[1..]) |s| chain = b.bin(.@"or", chain, b.bin(.eq, lhs, b.str(s)));

    const recognized = (try e.buildInSet(chain, chain.binary)) orelse return error.TestUnexpectedResult;
    try t.expect(recognized.set == .str);
    try f.pdv.set("c", .{ .str = "B" });
    try t.expectEqual(@as(f64, 1), (try e.eval(chain)).num);

    // The last literal is inspected first. A numeric at the left end must
    // still reject a mixed list after the first character literal is seen.
    var mixed = b.bin(.eq, lhs, b.num(2));
    for (literals[1..]) |s| mixed = b.bin(.@"or", mixed, b.bin(.eq, lhs, b.str(s)));
    try t.expect((try e.buildInSet(mixed, mixed.binary)) == null);
}

test "logical and/or/not over SAS truthiness" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    try t.expectEqual(@as(f64, 0), (try e.eval(b.bin(.@"and", b.num(1), b.num(0)))).num);
    try t.expectEqual(@as(f64, 1), (try e.eval(b.bin(.@"or", b.num(0), b.num(7)))).num);
    try t.expectEqual(@as(f64, 1), (try e.eval(b.un(.not, b.miss()))).num); // NOT . = 1
    try t.expectEqual(@as(f64, 0), (try e.eval(b.un(.not, b.num(3)))).num);
}

test "concat coerces, variables resolve from the PDV, char→num coercion" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // "Jane" || " " || "Doe"
    const name = b.bin(.concat, b.bin(.concat, b.str("Jane"), b.str(" ")), b.str("Doe"));
    try t.expectEqualStrings("Jane Doe", (try e.eval(name)).str);

    // variable lookup (case-insensitive via PDV); unknown var → missing
    try f.pdv.set("Age", .{ .num = 40 });
    try t.expectEqual(@as(f64, 42), (try e.eval(b.bin(.add, b.vbl("AGE"), b.num(2)))).num);
    try t.expect((try e.eval(b.vbl("nope"))).isMissing());

    // char used in arithmetic auto-converts: "10" + 5 = 15
    try t.expectEqual(@as(f64, 15), (try e.eval(b.bin(.add, b.str("10"), b.num(5)))).num);

    // numeric used in concat auto-converts BEST12. RIGHT-JUSTIFIED in a 12-wide
    // field (Language Reference: Concepts p.124, BUG-numcharwidth): 14 || "!" = "          14!"
    try t.expectEqualStrings("          14!", (try e.eval(b.bin(.concat, b.num(14), b.str("!")))).str);
    // a missing pads too, keeping its `.` letter
    try t.expectEqualStrings("           .x", (try e.eval(b.bin(.concat, b.miss(), b.str("x")))).str);
}

test "concat pads a char VARIABLE to its declared length (BUG-concatnopad)" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // length t $5; t="fox" — stored unpadded, declared width 5
    const ti = try f.pdv.declare("t", .char);
    f.pdv.vars.items[ti].len = 5;
    try f.pdv.set("t", .{ .str = "fox" });

    // t || "!" → "fox  !" (SAS pads the variable; the literal keeps its width)
    try t.expectEqualStrings("fox  !", (try e.eval(b.bin(.concat, b.vbl("t"), b.str("!")))).str);
    // "!" || t → "!fox  " (padding is positional)
    try t.expectEqualStrings("!fox  ", (try e.eval(b.bin(.concat, b.str("!"), b.vbl("t")))).str);
    // var || var: both pad — length a $3 b $3; a="x"; b="y" → "x  y  "
    const ai = try f.pdv.declare("a", .char);
    f.pdv.vars.items[ai].len = 3;
    try f.pdv.set("a", .{ .str = "x" });
    const bi = try f.pdv.declare("bb", .char);
    f.pdv.vars.items[bi].len = 3;
    try f.pdv.set("bb", .{ .str = "y" });
    try t.expectEqualStrings("x  y  ", (try e.eval(b.bin(.concat, b.vbl("a"), b.vbl("bb")))).str);
    // a NO-declared-length char var keeps its raw stored value
    try f.pdv.set("plain", .{ .str = "xy" });
    try t.expectEqualStrings("xy!", (try e.eval(b.bin(.concat, b.vbl("plain"), b.str("!")))).str);
    // an all-blank char var contributes its full declared width of blanks
    try f.pdv.set("t", .{ .str = "" });
    try t.expectEqualStrings("     !", (try e.eval(b.bin(.concat, b.vbl("t"), b.str("!")))).str);
}

// BUG-prxmatchpad test hook: captures the LAST argument the PRX function
// received — the SUBJECT slot in all three forms (prxmatch: args[1];
// prxchange/prxposn: args[2]) — so the padding is pinned at the exact boundary
// the fix changed: what the evaluator hands the function layer. null = the arg
// arrived as something other than a string (e.g. 2-arg prxposn's numeric n).
var prxpad_subject: ?[]const u8 = null;
fn prxpadEcho(ev: *Evaluator, name: []const u8, args: []const Value) Error!Value {
    _ = ev;
    _ = name;
    prxpad_subject = if (args.len > 0 and args[args.len - 1] == .str) args[args.len - 1].str else null;
    return Value.missing;
}

test "PRX subject: a bare char VARIABLE pads to its declared width (BUG-prxmatchpad)" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    e.call_fn = &prxpadEcho;
    const b = f.b();

    // length s $8; s="abc" — stored unpadded (EPIC-charfixedwidth), declared 8
    const si = try f.pdv.declare("s", .char);
    f.pdv.vars.items[si].len = 8;
    try f.pdv.set("s", .{ .str = "abc" });

    const mk = struct { // name(args…) from expr pointers
        fn f2(al: std.mem.Allocator, name: []const u8, args: []const *const ast.Expr) *const ast.Expr {
            const cargs = al.alloc(ast.Expr, args.len) catch unreachable;
            for (args, 0..) |a, i| cargs[i] = a.*;
            const c = al.create(ast.Expr) catch unreachable;
            c.* = .{ .call = .{ .name = name, .args = cargs } };
            return c;
        }
    }.f2;

    // prxmatch('/abc$/', s): the subject ARRIVES as "abc"+5 blanks (the engine
    // then fails `$` → m=0; that end-to-end pin is bug_prxmatchpad.sas)
    _ = try e.eval(mk(f.arena.allocator(), "prxmatch", &.{ b.str("/abc$/"), b.vbl("s") }));
    try t.expectEqualStrings("abc" ++ "     ", prxpad_subject.?);
    // prxchange(rx, -1, s): the args[2] subject pads the same way
    _ = try e.eval(mk(f.arena.allocator(), "prxchange", &.{ b.vbl("rx"), b.num(-1), b.vbl("s") }));
    try t.expectEqualStrings("abc" ++ "     ", prxpad_subject.?);
    // prxposn(rx, 1, s): the args[2] source pads; the 2-arg form's last arg is
    // the numeric n — never an early string conversion
    _ = try e.eval(mk(f.arena.allocator(), "prxposn", &.{ b.vbl("rx"), b.num(1), b.vbl("s") }));
    try t.expectEqualStrings("abc" ++ "     ", prxpad_subject.?);
    _ = try e.eval(mk(f.arena.allocator(), "prxposn", &.{ b.vbl("rx"), b.num(1) }));
    try t.expect(prxpad_subject == null);
    // a LITERAL subject keeps its own width — no declared length to pad to
    _ = try e.eval(mk(f.arena.allocator(), "prxmatch", &.{ b.str("/abc$/"), b.str("abc") }));
    try t.expectEqualStrings("abc", prxpad_subject.?);
    // a computed expression — "abc"||"" — arrives unpadded (the documented
    // fallthrough: only the BARE variable pads; the trim(s) idiom is pinned
    // end-to-end in bug_prxmatchpad.sas, where the real function table is live
    // and a nested call is not intercepted by this echo)
    const cat = b.bin(.concat, b.str("abc"), b.str(""));
    _ = try e.eval(mk(f.arena.allocator(), "prxmatch", &.{ b.str("/abc$/"), cat }));
    try t.expectEqualStrings("abc", prxpad_subject.?);
    // a no-declared-length char var and a NUMERIC var take the ordinary path
    // (the numeric stays .num — char conversion is the callee's job, as before)
    try f.pdv.set("plain", .{ .str = "abc" });
    _ = try e.eval(mk(f.arena.allocator(), "prxmatch", &.{ b.str("/abc$/"), b.vbl("plain") }));
    try t.expectEqualStrings("abc", prxpad_subject.?);
    try f.pdv.set("n", .{ .num = 12 });
    _ = try e.eval(mk(f.arena.allocator(), "prxmatch", &.{ b.str("/12/"), b.vbl("n") }));
    try t.expect(prxpad_subject == null);
}

test "array subscript: out-of-range is a SAS ERROR that aborts the step (BUG-arrayoorerror)" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const a = f.arena.allocator();
    const b = f.b();

    try f.pdv.set("x1", .{ .num = 10 });
    try f.pdv.set("x2", .{ .num = 20 });
    const elems: []const []const u8 = &.{ "x1", "x2" };
    const ref = struct {
        fn make(al: std.mem.Allocator, els: []const []const u8, idx: *const ast.Expr) *const ast.Expr {
            const ex = al.create(ast.Expr) catch unreachable;
            ex.* = .{ .array_ref = .{ .name = "a", .elements = els, .index = idx } };
            return ex;
        }
    }.make;

    // in-range reads are unchanged
    try t.expectEqual(@as(f64, 20), (try e.eval(ref(a, elems, b.num(2)))).num);
    // huge/negative/zero subscripts: ERROR + ExecError, never a @intFromFloat panic
    try t.expectError(error.ExecError, e.eval(ref(a, elems, b.num(1e300))));
    try t.expectError(error.ExecError, e.eval(ref(a, elems, b.num(-1e300))));
    try t.expectError(error.ExecError, e.eval(ref(a, elems, b.num(0))));
    // the ERROR is captured in diagnostics (no spawned abort), _ERROR_ flagged
    try t.expect(f.diags.hasErrors());
    try t.expectEqual(@as(f64, 1), f.pdv.get("_error_").?.num);
    // a MISSING (NaN) subscript is out of range too — fails loud, not soft
    // (BUG-arraysubmissing): a missing accumulator key must halt, not silently
    // read/write missing. Previously exempted; now routed through subscriptOor.
    try t.expectError(error.ExecError, e.eval(ref(a, elems, b.miss())));
    try t.expect(f.diags.hasErrors());
    try t.expectEqual(@as(f64, 1), f.pdv.get("_error_").?.num);
    // eval itself latches no state: in-range still evaluates afterwards
    try t.expectEqual(@as(f64, 10), (try e.eval(ref(a, elems, b.num(1)))).num);
}

test "unset call hook reports unsupported and yields missing" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const a = f.arena.allocator();

    const args = a.alloc(ast.Expr, 1) catch unreachable;
    args[0] = .{ .num = 1 };
    const call = a.create(ast.Expr) catch unreachable;
    call.* = .{ .call = .{ .name = "sum", .args = args } };

    try t.expect((try e.eval(call)).isMissing());
    try t.expect(f.diags.hasErrors());
}

// GAP-ofcolonprefix test hook: records the argv the OF-prefix expansion built.
var ofprefix_last_n: usize = undefined;
fn ofprefixEcho(ev: *Evaluator, name: []const u8, args: []const Value) Error!Value {
    _ = ev;
    _ = name;
    var s: f64 = 0;
    for (args) |v| s += v.num;
    ofprefix_last_n = args.len;
    return .{ .num = s };
}

test "GAP-ofcolonprefix: __ofprefix expands against the live PDV; empty match is a loud ERROR" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    e.call_fn = &ofprefixEcho;
    const a = f.arena.allocator();
    const mk = struct { // sum(__ofprefix(pfx) [, var])
        fn f2(al: std.mem.Allocator, pfx: []const u8, extra: ?[]const u8) *const ast.Expr {
            const pargs = al.alloc(ast.Expr, 1) catch unreachable;
            pargs[0] = .{ .str = pfx };
            const sargs = al.alloc(ast.Expr, if (extra == null) 1 else 2) catch unreachable;
            sargs[0] = .{ .call = .{ .name = "__ofprefix", .args = pargs } };
            if (extra) |nm| sargs[1] = .{ .variable = nm };
            const c = al.create(ast.Expr) catch unreachable;
            c.* = .{ .call = .{ .name = "sum", .args = sargs } };
            return c;
        }
    }.f2;

    try f.pdv.set("x1", .{ .num = 10 });
    try f.pdv.set("X2", .{ .num = 20 }); // case-insensitive prefix match
    try f.pdv.set("y", .{ .num = 99 }); // not swept in
    try f.pdv.set("_error_", .{ .num = 1 }); // automatic: exempt even under `_:`

    // sum(of x:) → x1+X2 = 30 across two expanded args; y untouched
    try t.expectEqual(@as(f64, 30), (try e.eval(mk(a, "x", null))).num);
    try t.expectEqual(@as(usize, 2), ofprefix_last_n);
    // mixed with a plain arg: sum(of x: y) → 129
    try t.expectEqual(@as(f64, 129), (try e.eval(mk(a, "x", "y"))).num);
    try t.expectEqual(@as(usize, 3), ofprefix_last_n);
    // `_:` matches only the _error_ automatic (exempt) → loud ERROR + missing
    try t.expect((try e.eval(mk(a, "_", null))).isMissing());
    try t.expect(f.diags.hasErrors());
    try t.expect(std.mem.indexOf(u8, f.diags.list.items[f.diags.count() - 1].message, "matched no variables") != null);

    // an ordinary no-match prefix: same loud ERROR (rc 1 — no markGap)
    var f2 = fixture();
    defer f2.deinit();
    f2.prime();
    var e2 = f2.ev();
    e2.call_fn = &ofprefixEcho;
    try f2.pdv.set("y", .{ .num = 1 });
    try t.expect((try e2.eval(mk(f2.arena.allocator(), "zz", null))).isMissing());
    try t.expect(f2.diags.hasErrors());

    // evaluated AS the call (the CALL-statement path, args evaluated singly)
    // it is a loud GAP error, never a fabricated missing
    const a2 = f2.arena.allocator();
    const pargs = a2.alloc(ast.Expr, 1) catch unreachable;
    pargs[0] = .{ .str = "y" };
    const direct = a2.create(ast.Expr) catch unreachable;
    direct.* = .{ .call = .{ .name = "__ofprefix", .args = pargs } };
    try t.expectError(error.ExecError, e2.eval(direct));
}

test "GH#74: implicit conversions in an expression log the SAS NOTE" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // char→num in an expression: "123" * 1 → converted note, valid parse (case 1)
    _ = try e.eval(b.bin(.mul, b.str("123"), b.num(1)));
    try t.expectEqual(@as(usize, 1), f.diags.count());
    try t.expect(std.mem.indexOf(u8, f.diags.list.items[0].message, "converted to numeric") != null);

    // unparsable char→num: converted note + invalid-data note, then the
    // missing-generated note (GAP-missgennote — the mul's operand is missing)
    _ = try e.eval(b.bin(.mul, b.str("abc"), b.num(1)));
    try t.expectEqual(@as(usize, 4), f.diags.count());
    try t.expect(std.mem.indexOf(u8, f.diags.list.items[2].message, "Invalid numeric data, 'abc'") != null);
    try t.expect(std.mem.indexOf(u8, f.diags.list.items[3].message, "Missing values were generated") != null);

    // num→char in an expression: 42 || "x" → converted-to-char note (case 2)
    _ = try e.eval(b.bin(.concat, b.num(42), b.str("x")));
    try t.expectEqual(@as(usize, 5), f.diags.count());
    try t.expect(std.mem.indexOf(u8, f.diags.list.items[4].message, "converted to character") != null);
}

test "NOTE-invalidnumdataloc: no frozen 'line 0 column 0' in the rendered NOTE (GH#78)" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // AST expressions carry no source span, so these NOTEs have no honest
    // position to print — they must OMIT it, not freeze 0/0 into the text.
    _ = try e.eval(b.bin(.mul, b.str("abc"), b.num(1)));
    try t.expectEqualStrings("Invalid numeric data, 'abc'.", f.diags.list.items[1].message);
    _ = try e.eval(b.bin(.div, b.num(1), b.num(0)));
    try t.expectEqualStrings("Division by zero detected.", f.diags.list.items[3].message);
    // The RENDERED log: plain "NOTE: …" — no "(L0)" tag, no position text.
    const log = try f.diags.render();
    try t.expect(std.mem.indexOf(u8, log, "NOTE: Invalid numeric data, 'abc'.\n") != null);
    try t.expect(std.mem.indexOf(u8, log, "NOTE: Division by zero detected.\n") != null);
    try t.expect(std.mem.indexOf(u8, log, "(L0") == null);
    try t.expect(std.mem.indexOf(u8, log, "column 0") == null);
}

test "GAP-missgennote: arithmetic on a missing operand logs SAS's NOTE" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();
    const want = "Missing values were generated as a result of performing an operation on missing values.";

    // y = . + 3 → missing, one NOTE (captured diagnostics)
    try t.expect((try e.eval(b.bin(.add, b.miss(), b.num(3)))).isMissing());
    try t.expectEqual(@as(usize, 1), f.diags.count());
    try t.expectEqualStrings(want, f.diags.list.items[0].message);

    // x * missing-variable → missing, second NOTE
    try f.pdv.set("x", Value.missing);
    try t.expect((try e.eval(b.bin(.mul, b.num(2), b.vbl("x")))).isMissing());
    try t.expectEqual(@as(usize, 2), f.diags.count());
    try t.expectEqualStrings(want, f.diags.list.items[1].message);

    // both operands present → silent
    try t.expectEqual(@as(f64, 5), (try e.eval(b.bin(.add, b.num(2), b.num(3)))).num);
    try t.expectEqual(@as(usize, 2), f.diags.count());
}

test "BUG-exprnoerrorvar: invalid conversion / div-by-zero in an expression set _ERROR_=1" {
    var f = fixture();
    defer f.deinit();
    f.prime();
    var e = f.ev();
    const b = f.b();

    // executor resets _ERROR_ to 0 at the top of each iteration; model that.
    try f.pdv.set("_error_", .{ .num = 0 });
    _ = try e.eval(b.bin(.mul, b.str("abc"), b.num(1))); // invalid char→num
    try t.expectEqual(@as(f64, 1), f.pdv.get("_error_").?.num);

    try f.pdv.set("_error_", .{ .num = 0 });
    _ = try e.eval(b.bin(.div, b.num(5), b.num(0))); // division by zero
    try t.expectEqual(@as(f64, 1), f.pdv.get("_error_").?.num);

    // valid conversion does NOT flag it
    try f.pdv.set("_error_", .{ .num = 0 });
    _ = try e.eval(b.bin(.mul, b.str("12"), b.num(1)));
    try t.expectEqual(@as(f64, 0), f.pdv.get("_error_").?.num);
}

test "special missings order: ._ < . < .A < .Z < number (G-specialmiss)" {
    const V = Value;
    try t.expect(cmpNum(V.specialMissing('_').num, V.missing.num) == .lt);
    try t.expect(cmpNum(V.missing.num, V.specialMissing('A').num) == .lt);
    try t.expect(cmpNum(V.specialMissing('A').num, V.specialMissing('Z').num) == .lt);
    try t.expect(cmpNum(V.specialMissing('Z').num, 5) == .lt);
    try t.expect(cmpNum(V.specialMissing('A').num, V.specialMissing('A').num) == .eq);
}
