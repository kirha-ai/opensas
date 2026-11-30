/* expect-rc: 1 */
/* S154 physical pp.8593–8595. Real SAS 9.4 (2026-11-28): DELETE of a variable
   used in a RESTRICT statement logs "ERROR: Variable z cannot be deleted
   because it is used in a RESTRICT statement.", keeps z, relabels the model
   MODEL1.1 and PRINT lists the unchanged z=0 fit (b=(10,11/5,0), SSE 38/5). */
ods graphics off;
data sample;
input x z y;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
;
proc reg data=sample;
model y=x z;
restrict z=0;
run;
delete z;
print;
run;
quit;
