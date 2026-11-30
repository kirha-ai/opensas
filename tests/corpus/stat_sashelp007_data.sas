/* STAT-SASHELP-007: SASHELP.THICK / VOTE1980 / SPRINGS built-in public sample
 * data (exported from SAS 9.4M9; see src/sashelp_tsv.zig). Expected listing
 * produced by SAS 9.4M9 from this exact program (page-start blank lines
 * omitted, as in the other FILE PRINT fixtures). */
options nodate nonumber nocenter linesize=120 pagesize=max;
data _null_;
  file print;
  set sashelp.thick end=e nobs=nobs;
  se + East; sn + North; st + Thick;
  if _n_ = 1 then put 'THICK ' nobs= ;
  if _n_ in (1, 2, 75) then put East= North= Thick=;
  if e then do;
    lt = vlabel(Thick); le = vlabel(East);
    put 'THICK ' se= sn= st= lt= le=;
  end;
run;
data _null_;
  file print;
  set sashelp.vote1980 end=e nobs=nobs;
  array v{*} LogVoteRate Pop Edu Houses Income Longitude Latitude;
  s1 + LogVoteRate; s2 + Pop; s3 + Edu; s4 + Houses; s5 + Income; s6 + Longitude; s7 + Latitude;
  if Latitude > 0.5 then north + 1;
  if _n_ = 1 then put 'VOTE1980 ' nobs= ;
  if _n_ in (1, 3107) then put LogVoteRate= Pop= Edu= Houses= / Income= Longitude= Latitude=;
  if e then do;
    put 'SUMS ' s1= s2= s3= s4= / s5= s6= s7= north=;
    do i = 1 to 7; lab = vlabel(v{i}); nm = vname(v{i}); put nm= lab=; end;
  end;
run;
data _null_;
  file print;
  set sashelp.springs end=e nobs=nobs;
  if Type = 'Hotspring' then nhs + 1;
  if not missing(Celsius) then sc + Celsius;
  if _n_ = 1587 then put Latitude= Longitude= Name= Area= Type= Farenheit= Celsius=;
  if e then put 'SPRINGS ' nobs= nhs= sc=;
run;
