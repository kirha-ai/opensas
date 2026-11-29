/* expect-rc: 2
 * STAT-SURVEYREG-001: CLASS formats outside the SAS-verified families stay a
 * loud gap (D-009) without a listing: COMMA8.2 (which the shared FORMAT
 * statement scan reads as the bare spec `.2`) must not be shown as w.d.
 * Invented data.
 */
data d;
input y x k;
datalines;
3 1 9
4 2 10
6 3 1.2
7 1 1.4
2 2 10
6 4 9
5 1 1.2
8 3 1.4
;
proc surveyreg data=d;
class k;
format k comma8.2;
model y = x k;
run;
