//! STAT-ACECLUS-001 unit checks with independent values.
const std = @import("std");
const aceclus = @import("aceclus.zig");

test "STAT-ACECLUS-001 F quantile matches the threshold of the reference listing" {
    // Reference listing (Iris, n=150, v=4, P=0.02): Threshold = 0.334211 =
    // sqrt(F(4,146)^-1(0.02)^(146/149)).
    const q = aceclus.fQuantile(0.02, 4, 146);
    const th = @sqrt(std.math.pow(f64, q, 146.0 / 149.0));
    try std.testing.expectApproxEqAbs(@as(f64, 0.334211), th, 5e-7);
    // F(1,1) median is 1 exactly (symmetry of F(d,d) about 1 in the median).
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), aceclus.fQuantile(0.5, 1, 1), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), aceclus.fQuantile(0.5, 10, 10), 1e-12);
}
