/* GAP-sysinfometa: PROC MEANS OUTPUT IDGROUP. Expected values from SAS 9.4
   runs: MIN/MAX order the observations (ties broken by the next MIN/MAX
   variable, then input order — the first wins, the last under LAST); missing
   MIN/MAX values are skipped unless MISSING; without MIN/MAX the first
   observations are taken. OUT[n] names get _1.._n, grouped by variable, and
   an omitted name is the variable's. OBS adds _OBS_, the observation number
   after WHERE (BY groups and dropped missing-CLASS rows do not renumber). */
data d;
  input g $ id $ k x y;
  label id='Subject';
  format y 5.1;
  datalines;
a s1 1 1 10
a s2 2 2 20
b s3 1 3 30
b s4 1 4 40
b s5 2 5 50
a s6 2 6 60
a s7 3 6 70
b s8 3 . 80
;
proc means data=d noprint;
  class g;
  output out=i1 mean(x)=mx idgroup(max(x) out(id y)=maxid maxy);
run;
proc print data=i1; run;
proc means data=d noprint;
  class g;
  output out=i2 idgroup(min(x) out[2](id)=lo) idgroup(max(y) out[3](id x)=);
run;
proc print data=i2; run;
proc means data=d noprint;
  output out=i3 idgroup(max(x) last out(id)=hi) idgroup(min(x) missing out(id)=lom);
run;
proc print data=i3; run;
proc means data=d noprint;
  class g;
  output out=i4 idgroup(out[2](id)=first);
run;
proc print data=i4; run;
proc means data=d noprint;
  class g;
  output out=i5 idgroup(max(x k) out(id)=t) sum(y)=sy;
run;
proc print data=i5; run;
data _null_;
  set i1(obs=1);
  length t $ 40;
  t = vlabel(maxid); put 'maxid label: ' t;
  t = vtype(maxid); put 'maxid type: ' t;
  t = vformat(maxy); put 'maxy format: ' t;
run;

data e;
  input g $ id $ k x y;
  datalines;
a s1 1 1 10
a s2 2 2 20
b s3 1 3 30
. s9 1 9 90
b s4 1 4 40
b s5 2 5 50
a s6 2 6 60
a s7 3 6 70
b s8 3 . 80
;
proc means data=e noprint;
  class g;
  output out=o1 idgroup(max(x) obs out(id)=);
run;
proc print data=o1; run;
proc means data=e(where=(k>1)) noprint;
  class g;
  output out=o2 idgroup(max(x) obs out[2](id)=top);
run;
proc print data=o2; run;
proc means data=e noprint;
  where k < 3;
  class g / missing;
  output out=o3 idgroup(min(x) obs out(id)=lo) / ways levels;
run;
proc print data=o3; run;
proc sort data=e out=es; by k; run;
proc means data=es noprint;
  by k;
  output out=o4 idgroup(max(y) obs out(id x)=);
run;
proc print data=o4; run;
