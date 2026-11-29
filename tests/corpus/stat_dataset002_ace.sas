/* expect-rc: 1
 * STAT-DATASET-002: TYPE=ACE (S154 p.10871; ACECLUS OUTSTAT=, pp.1023-1024)
 * on SASHELP.IRIS (public data). Checks the TYPE=ACE member attribute, the
 * reserved _TYPE_ $8 / _NAME_ $16 variables, the row layout MEAN STD N COV*p
 * ACE*p EIGENVAL RAWSCORE*p SCORE*p with symmetric COV/ACE blocks, the TYPE=
 * being dropped by a DATA step copy, PROC SCORE reading the _TYPE_=SCORE rows
 * of a TYPE=ACE set, and the PROPORTION=/Threshold display for several P=
 * (SHORT: no coefficient tables). Expected output = a SAS 9.4 run of this
 * exact program (2026-11-29). rc 1: SAS warns "Iteration limit exceeded."
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
proc aceclus data=sashelp.iris p=.02 noprint outstat=s; var SepalLength SepalWidth PetalLength PetalWidth; run;
data c; set s; run;
proc score data=sashelp.iris(obs=5) score=s out=sc; var SepalLength SepalWidth PetalLength PetalWidth; run;
/* One FILE PRINT step: member attributes, the rows, the COV/ACE symmetry
 * (largest |a(i,j) - a(j,i)| per block) and the SCORE result. */
data _null_; set s(in=ins) sc(in=insc keep=Can1-Can4); file print;
  length ty cty $16 t $8 n $16;
  array v{4} SepalLength SepalWidth PetalLength PetalWidth;
  array m{2,4,4} _temporary_;
  if _n_ = 1 then do;
    h=open('s'); ty=attrc(h,'TYPE'); nobs=attrn(h,'NOBS'); nv=attrn(h,'NVARS'); r=close(h);
    h=open('c'); cty=attrc(h,'TYPE'); r=close(h); cl=lengthn(cty);
    put 'type=' ty 'nobs=' nobs 'nvars=' nv 'copy-type-length=' cl;
    lt = vlength(_type_); ln = vlength(_name_);
    put 'lengths ' lt ln;
  end;
  if insc then do;
    if first_score = . then do b = 1 to 2; d = 0;
      do i = 1 to 4; do j = 1 to 4; d = max(d, abs(m{b,i,j} - m{b,j,i})); end; end;
      put 'block ' b 'asymmetry=' d;
    end;
    first_score = 1; retain first_score;
    put 'score ' (Can1-Can4) (12.6 +1);
    return;
  end;
  t = _type_; n = _name_;
  put t $8. +1 n $16. +1 (SepalLength SepalWidth PetalLength PetalWidth) (12.6 +1);
  if _type_ in ('COV','ACE') then do;
    b = (_type_ = 'ACE') + 1; k + 1; if k > 4 then k = 1;
    do j = 1 to 4; m{b,k,j} = v{j}; end;
  end;
run;
proc aceclus data=sashelp.iris p=.05 short; var SepalLength SepalWidth PetalLength PetalWidth; run;
proc aceclus data=sashelp.iris p=.15 short; var SepalLength SepalWidth PetalLength PetalWidth; run;
proc aceclus data=sashelp.iris p=.5 short; var SepalLength SepalWidth PetalLength PetalWidth; run;
