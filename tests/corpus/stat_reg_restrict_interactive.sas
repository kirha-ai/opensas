/* S154 physical pp.8593–8595. Real SAS 9.4 (2026-11-28): an interactive
   RESTRICT after RUN replaces the earlier group's restrictions and is listed
   by the next PRINT (x=0 then z=0: second listing has x=2.2, z=0). DELETE of
   an unrestricted variable keeps the remaining restriction (delete x with
   z=0 leaves the mean model: b0=9.8, SSE=SST=56.8, lambda=14.8). Several
   RESTRICT statements in one interactive group accumulate in order (third
   step: z=0 then x=0 lists lambda 14 then 22). */
ods graphics off;
data four;
input x z y;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
;
data five;
set four end=last;
output;
if last then do; x=3; z=-1; y=9; output; end;
run;
proc reg data=four;
model y=x z;
restrict x=0;
run;
restrict z=0;
print;
run;
quit;
proc reg data=five;
model y=x z;
restrict z=0;
run;
delete x;
print;
run;
quit;
proc reg data=four;
model y=x z;
restrict x=0;
run;
restrict z=0;
restrict x=0;
print;
run;
quit;
