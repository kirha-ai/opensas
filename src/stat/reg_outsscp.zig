//! STAT-DATASET-007: PROC REG OUTSSCP= — the TYPE=SSCP data set of S154
//! Appendix A "TYPE=SSCP Data Sets" (PDF pp. 10891-10892, Example A.4 /
//! Figure A.5). Layout verified against two batched SAS 9.4 runs of invented
//! data (tests/corpus/stat_dataset007_reg_outsscp.sas):
//! - member TYPE=SSCP, label "Sum of Squares and Crossproducts";
//! - BY variables, `_TYPE_` $8 (no label), `_NAME_` $max(9, longest name)
//!   labelled "Variable", `Intercept` labelled "Intercept", then the analysis
//!   variables: each initial MODEL's regressors then its dependents (first
//!   appearance), then VAR-statement variables; variable labels are kept,
//!   formats are not;
//! - per BY group one `SSCP` row per variable (Intercept first: its row and
//!   column are the sums, its diagonal the observation count) and one `N` row;
//! - one crossproducts matrix for all variables: an observation missing any
//!   of them is left out (REG's rule); WEIGHT multiplies the crossproducts and
//!   leaves N the count; FREQ multiplies both (N = sum of frequencies); NOINT
//!   does not remove the Intercept row/column.
//! ponytail: an observation with a nonpositive WEIGHT is a loud gap (its SAS
//! contribution to N was not verified); the rest reuses REG's usable-row rule.
const std = @import("std");
const proc = @import("../proc.zig");
const diag = @import("../diag.zig");
const Dataset = @import("../dataset.zig").Dataset;
const Value = @import("../value.zig").Value;
const Spec = @import("reg_parse.zig").Spec;

fn appendUnique(a: std.mem.Allocator, list: *std.ArrayList(usize), c: usize) !void {
    if (std.mem.indexOfScalar(usize, list.items, c) == null) try list.append(a, c);
}

/// Analysis variables in SAS's OUTSSCP= order.
pub fn variables(a: std.mem.Allocator, spec: Spec) ![]const usize {
    var vars: std.ArrayList(usize) = .empty;
    for (spec.models) |m| {
        for (m.regressors) |c| try appendUnique(a, &vars, c);
        try appendUnique(a, &vars, m.dependent);
    }
    for (spec.required) |c| try appendUnique(a, &vars, c);
    return vars.items;
}

pub const Builder = struct {
    ds: *Dataset,
    vars: []const usize,
    by: []const usize,

    pub fn init(a: std.mem.Allocator, spec: Spec, member: []const u8) !Builder {
        const src = spec.ds;
        const vars = try variables(a, spec);
        const out = try a.create(Dataset);
        out.* = Dataset.init(a, member);
        out.ds_type = "SSCP";
        out.label = "Sum of Squares and Crossproducts";
        for (spec.by) |c| try out.columns.append(a, src.columns.items[c]);
        var name_len: usize = 9;
        for (vars) |c| name_len = @max(name_len, src.columns.items[c].name.len);
        try out.columns.append(a, .{ .name = "_TYPE_", .type = .char, .len = 8 });
        try out.columns.append(a, .{ .name = "_NAME_", .type = .char, .len = name_len, .label = "Variable" });
        try out.columns.append(a, .{ .name = "Intercept", .type = .num, .len = 8, .label = "Intercept" });
        for (vars) |c| {
            const col = src.columns.items[c];
            try out.columns.append(a, .{ .name = col.name, .type = .num, .len = 8, .label = col.label });
        }
        return .{ .ds = out, .vars = vars, .by = spec.by };
    }

    /// Append one BY group's SSCP and N rows.
    pub fn group(self: Builder, a: std.mem.Allocator, d: *diag.Diagnostics, spec: Spec, rows: []const []const Value) diag.Error!void {
        const k = self.vars.len + 1;
        const m = try a.alloc(f64, k * k);
        @memset(m, 0);
        const z = try a.alloc(f64, k);
        var n: f64 = 0;
        for (rows) |row| {
            var usable = true;
            for (self.vars) |c| if (std.math.isNan(row[c].num)) {
                usable = false;
            };
            if (!usable) continue;
            const weight = if (spec.weight) |c| row[c].num else if (spec.summary_weight) |c| row[c].num else 1;
            const frequency = if (spec.freq) |c| row[c].num else 1;
            if (std.math.isNan(frequency) or frequency < 1) continue;
            if (std.math.isNan(weight)) continue;
            if (weight <= 0) return proc.failGap(d, 0, "PROC REG: OUTSSCP= with a nonpositive WEIGHT value is not implemented", .{});
            if (!std.math.isFinite(weight) or !std.math.isFinite(frequency)) return d.fail(error.ExecError, 0, "PROC REG: nonfinite frequency or weight", .{});
            z[0] = 1;
            for (self.vars, 1..) |c, j| {
                if (!std.math.isFinite(row[c].num)) return d.fail(error.ExecError, 0, "PROC REG: nonfinite analysis value", .{});
                z[j] = row[c].num;
            }
            const f = @floor(frequency);
            const w = weight * f;
            for (0..k) |r| for (0..k) |s| {
                m[r * k + s] += w * z[r] * z[s];
            };
            n += f;
        }
        const rep = if (rows.len > 0) rows[0] else return;
        const cells = self.by.len + 2 + k;
        for (0..k) |r| {
            const out_row = try a.alloc(Value, cells);
            for (self.by, 0..) |c, b| out_row[b] = rep[c];
            out_row[self.by.len] = .{ .str = "SSCP" };
            out_row[self.by.len + 1] = .{ .str = if (r == 0) "Intercept" else spec.ds.columns.items[self.vars[r - 1]].name };
            for (0..k) |s| out_row[self.by.len + 2 + s] = .{ .num = m[r * k + s] };
            try self.ds.appendRow(out_row);
        }
        const n_row = try a.alloc(Value, cells);
        for (self.by, 0..) |c, b| n_row[b] = rep[c];
        n_row[self.by.len] = .{ .str = "N" };
        n_row[self.by.len + 1] = .{ .str = "" };
        for (0..k) |s| n_row[self.by.len + 2 + s] = .{ .num = n };
        try self.ds.appendRow(n_row);
    }
};

test "STAT-DATASET-007 REG OUTSSCP= order and moments match SAS 9.4" {
    // SAS 9.4 run (case F of the fixture): model y=x on 5 rows gives
    // Intercept 5 15 39 / x 15 55 138 / y 39 138 351 / N 5.
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var src = Dataset.init(a, "a");
    try src.columns.append(a, .{ .name = "x", .type = .num });
    try src.columns.append(a, .{ .name = "y", .type = .num });
    const xs = [_]f64{ 1, 2, 3, 4, 5 };
    const ys = [_]f64{ 4, 6, 7, 9, 13 };
    for (xs, ys) |x, y| try src.appendRow(&.{ .{ .num = x }, .{ .num = y } });
    const Model = @import("reg_parse.zig").Model;
    const models = [_]Model{.{ .label = "MODEL1", .dependent = 1, .regressors = &.{0} }};
    const spec: Spec = .{ .ds = &src, .models = &models, .required = &.{ 1, 0 }, .by = &.{}, .descending = &.{}, .notsorted = false };
    var d = diag.Diagnostics.init(a);
    const b = try Builder.init(a, spec, "s");
    try b.group(a, &d, spec, src.rows.items);
    try std.testing.expectEqualStrings("SSCP", b.ds.ds_type.?);
    try std.testing.expectEqual(@as(usize, 4), b.ds.rows.items.len);
    try std.testing.expectEqual(@as(?usize, 9), b.ds.columns.items[1].len);
    const want = [_][4]f64{ .{ 5, 15, 39, 0 }, .{ 15, 55, 138, 0 }, .{ 39, 138, 351, 0 }, .{ 5, 5, 5, 0 } };
    for (want, 0..) |w, r| for (0..3) |s| try std.testing.expectEqual(w[s], b.ds.rows.items[r][2 + s].num);
}
