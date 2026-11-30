/* STAT-SASHELP-005: SASHELP.IRIS / JUNKMAIL / LEUTRAIN / LEUTEST built-in
 * public sample data (exported from SAS 9.4M9; see src/sashelp_tsv.zig and
 * src/sashelp_iris.zig). Expected listing produced by SAS 9.4M9 from this
 * exact program (page-start blank lines omitted, as in the other FILE PRINT
 * fixtures). */
options nodate nonumber nocenter linesize=120 pagesize=max;
data _null_;
  file print;
  set sashelp.iris end=e nobs=nobs;
  length vl $40;
  if Species = 'Setosa' then ns + 1;
  if Species = 'Versicolor' then nv + 1;
  if Species = 'Virginica' then ng + 1;
  sl + SepalLength; sw + SepalWidth; pl + PetalLength; pw + PetalWidth;
  if _n_ in (1, 51, 150) then put Species= SepalLength= SepalWidth= PetalLength= PetalWidth=;
  if e then do;
    vl = vlabel(PetalWidth);
    put 'IRIS ' nobs= ns= nv= ng= sl= sw= pl= pw= vl=;
  end;
run;
data _null_;
  file print;
  set sashelp.junkmail end=e nobs=nobs;
  length vl $40;
  if Class = 1 then junk + 1;
  if Test = 1 then tst + 1;
  if Class = 1 and Test = 0 then junktrain + 1;
  sfree + Free; sexcl + Exclamation; scap + CapTotal; slong + CapLong; savg + CapAvg;
  if _n_ in (1, 4601) then put Test= Make= _3D= Free= Exclamation= CapAvg= CapLong= CapTotal= Class=;
  if e then do;
    vl = vlabel(Class);
    put "JUNKMAIL " nobs= junk= tst= junktrain=;
    put sfree= sexcl= scap= slong= savg=;
    put vl=;
    vl = vlabel(_1999); put vl=;
  end;
run;
%macro leu(m);
data _null_;
  file print;
  set sashelp.&m end=e nobs=nobs;
  array g{*} x1-x7129;
  if y = 1 then pos + 1;
  if y = -1 then neg + 1;
  s1 + x1; s7129 + x7129; s3000 + x3000;
  do i = 1 to dim(g); tot + g[i]; end;
  if _n_ = 1 or e then put y= x1= x2= x3000= x7128= x7129=;
  if e then put "&m " nobs= pos= neg= s1= s3000= s7129= tot=;
run;
%mend;
%leu(leutrain)
%leu(leutest)
