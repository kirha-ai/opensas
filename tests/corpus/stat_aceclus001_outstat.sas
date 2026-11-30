/* STAT-ACECLUS-001: OUTSTAT= structure on SASHELP.IRIS (public data):
 * TYPE=ACE, _TYPE_ $8 and _NAME_ $16 then the analysis variables; rows MEAN,
 * STD, N, COV x4, ACE x4, EIGENVAL, RAWSCORE x4, SCORE x4. Expected values
 * are the BEST16. values printed by a batched SAS 9.4 run (2026-11-28),
 * rounded to 16.9 (well above the 1e-13 floating differences of the sums).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc aceclus data=sashelp.iris p=.02 noprint outstat=s4; var SepalLength SepalWidth PetalLength PetalWidth; run;
data _null_; set s4; file print;
  length t $8 n $16; t = _type_; n = _name_;
  lt = vlength(_type_); ln = vlength(_name_);
  if _n_ = 1 then put 'lengths ' lt ln;
  put t $8. +1 n $16. +1 (SepalLength SepalWidth PetalLength PetalWidth) (16.9 +1);
run;
