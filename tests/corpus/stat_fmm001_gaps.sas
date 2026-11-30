/* expect-rc: 2
 * STAT-FMM-001: PROC FMM paths that stay loud (D-009 gap, nothing listed).
 * The first step is the ticket's documented_feature program: its default
 * listing includes the Iteration History of SAS's dual quasi-Newton
 * optimizer, whose line search is undocumented and not reproduced. (A gap
 * ends the program, so the other unverified requests -- ITDETAILS,
 * convergence options, PLOTS=, WEIGHT, other distributions, K=3 -- are
 * asserted by the "STAT-FMM-001 valid but unimplemented" Zig test.) Yeast
 * counts from the published FMM Getting Started example.
 */
data yeast;
input count f;
n = 5;
datalines;
0 213
1 128
2 37
3 18
4 3
5 1
;
run;
proc fmm data=yeast seed=314159;
model count/n = / k=2;
freq f;
run;
