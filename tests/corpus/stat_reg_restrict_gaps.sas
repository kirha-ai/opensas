/* expect-rc: 2 */
/* STAT-REG-007 loud gap (real SAS 9.4 behaviour recorded 2026-11-28, probe
   P1): with two aliases (w=x+z, u=x-z) the equation x=0 resolves only one;
   SAS re-sweeps w, keeps u aliased as "u = - 2 * z + w" with z and w
   biased. That partial re-sweep is not implemented and fails loudly. */
options nosyntaxcheck;
ods graphics off;
data s6;
input x z v y;
w=x+z;
u=x-z;
datalines;
-2 -1 1 6
-1 -2 3 8
1 2 2 10
2 1 5 16
3 -1 4 9
0 2 1 7
;
proc reg data=s6; model y=x z w u; restrict x=0; run; quit;
