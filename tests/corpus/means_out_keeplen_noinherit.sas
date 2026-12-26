/* GAP-sysinfometa: PROC MEANS OUTPUT / KEEPLEN and / NOINHERIT. Expected
   metadata is real SAS 9.4 PROC CONTENTS OUT= output. NOINHERIT: statistic
   variables take no label/format/informat (AUTOLABEL still labels); BY, CLASS
   and ID variables keep theirs. KEEPLEN: statistics are stored in the analysis
   variable's byte length (3-7), so the value is truncated (mean 2.2 in 4
   bytes is 2.19999885559082). */
data h;
  length x 4 y 6 g $5 id $7;
  label x='X label' y='Y label' g='G label' id='ID label';
  format x 5.1 y 6.2 g $upcase5. id $6.;
  informat g $5. x 5.1;
  input g $ x y id $;
datalines;
a 1.1 2.5 idone
a 2.2 3.5 idtwo
a 3.3 4.5 idthr
b 4.4 5.5 idfou
;
run;
proc means data=h noprint nway; class g; id id; var x y;
  output out=k1 n=n mean=m max=mx std=sd / noinherit; run;
proc means data=h noprint nway; class g; id id; var x y;
  output out=k2 n=n mean=m max=mx std=sd / keeplen; run;
proc means data=h noprint nway; class g; id id; var x y;
  output out=k3 mean= / keeplen noinherit; run;
proc means data=h noprint; by g; var x;
  output out=k4 mean=m / keeplen autolabel; run;
proc means data=h noprint; by g; var x;
  output out=k5 mean=m / noinherit autolabel; run;
%macro meta(ds);
  proc contents data=&ds noprint out=_m(keep=varnum name type length format informat label); run;
  data _m_&ds; length ds $4; set _m; ds="&ds"; run;
%mend;
%meta(k1) %meta(k2) %meta(k3) %meta(k4) %meta(k5)
data meta; set _m_k1 _m_k2 _m_k3 _m_k4 _m_k5; run;
proc sort data=meta; by ds varnum; run;
proc print data=meta noobs; var ds varnum name type length format informat label; run;
data _null_; set k2; if g='a'; put 'k2 mean=' m best20.; run;
