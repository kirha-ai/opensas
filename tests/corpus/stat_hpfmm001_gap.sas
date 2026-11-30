/* expect-rc: 2
 * STAT-HPFMM-001: PROC HPFMM declarations, roles (MODEL events/trials, FREQ,
 * WEIGHT, ID, BY, PERFORMANCE NTHREADS=1) and observation selection are
 * implemented, but every non-empty listing continues with the maximum
 * likelihood iteration history of STAT-HPFMM-002, which opensas does not
 * reproduce. The step must fail visibly (D-009 gap) without a partial
 * listing. Yeast counts from the published HPFMM Getting Started example,
 * duplicated into two BY groups as the ticket's statement_by case does.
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
data two;
set yeast;
do b = 1 to 2;
output;
end;
run;
proc sort data=two;
by b;
run;
proc hpfmm data=two seed=314159;
by b;
model count/n = / k=2;
freq f;
weight w;
id count;
performance nthreads=1;
run;
