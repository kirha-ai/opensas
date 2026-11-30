/* STAT-VARATTR-001: a rename that changes only letter case. SAS 9.4 runs:
   the RENAME statement and an OUTPUT rename= (DATA step, PROC SORT OUT=)
   keep the stored spelling; an INPUT rename= and PROC DATASETS RENAME store
   the new spelling. Expected names/positions are from those SAS runs. */
data r; Oxygen=1; Other=2; run;
data r2; set r; rename Oxygen=OXYGEN; run;
data r2b; set r; rename oxygen=OXYgen; run;
data r3; set r(rename=(Oxygen=OXYGEN)); run;
data r4(rename=(Oxygen=OXYGEN)); set r; run;
data r5; set r; run;
proc datasets lib=work nolist; modify r5; rename Oxygen=OXYGEN; quit;
data r6; set r; run;
proc datasets lib=work nolist; modify r6; rename oxygen=oXYGEN; quit;
data r7; set r(rename=(oxygen=OxYgEn)); run;
data r8; set r; rename Oxygen=OXYGEN; OXYGEN2=OXYGEN+10; run;
proc sort data=r out=s1(rename=(Oxygen=OXYGEN)); by Other; run;
data a1; x=1; rename x=X; run;
data a2 a3; set r; rename Oxygen=OXYGEN; run;
data a4; set r(rename=(Oxygen=OXYGEN)); rename OXYGEN=oxygen; run;
data a5; set r; rename Oxygen=OXYGEN Other=Zed; run;
%macro show(ds);
data _null_; set &ds; array v{*} _numeric_; do i=1 to dim(v); n=vname(v{i}); put "N &ds " i n; end; run;
%mend;
%show(r2) %show(r2b) %show(r3) %show(r4) %show(r5) %show(r6) %show(r7) %show(r8)
%show(s1) %show(a1) %show(a2) %show(a3) %show(a4) %show(a5)
data _null_; set r8; put OXYGEN2=; run;
