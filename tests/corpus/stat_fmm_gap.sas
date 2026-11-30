/* expect-rc: 2
 * STAT-FMM-001: PROC FMM declarations, roles (MODEL events/trials, FREQ,
 * WEIGHT, ID, BY) and observation selection are implemented, but every
 * listing continues with the maximum likelihood iteration history of
 * STAT-FMM-002, which opensas does not reproduce. The step must fail visibly
 * (D-009 gap) without a partial listing. Yeast counts from the published
 * FMM Getting Started example.
 */
data yeast;
input count f;
n = 5;
w = 1;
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
weight w;
id count;
run;
