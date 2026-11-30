/* STAT-SCORE-002: the Getting Started path of PROC SCORE (SAS/STAT 15.4
   ch.109, pp.8904-8906): PROC FACTOR SCORE OUTSTAT= NOPRINT writes the
   standardized scoring coefficients (_TYPE_='SCORE', _NAME_=Factor1) after
   the PATTERN rows; PROC SCORE standardizes the raw data with the MEAN and
   STD rows, multiplies and sums, and carries the ID variable.
   Data: the 15 rows of the published Schools data (Chaseling 1996) that
   the guide prints on p.8904 (the full 120 rows are elided there as
   "... more lines ..."), plus an invented four-variable set retaining two
   factors (multi-factor SCORE row order). Expected: every value equals the
   SAS 9.4 / SAS/STAT 15.4 listing of this same program (one batched run,
   2026-11-28); only the PROC PRINT spacing is opensas's. */
options nodate nonumber nocenter linesize=120 pagesize=max;
title;
data Schools;
   input Type $ English Math Biology @@;
   datalines;
p 52 55 45 p 42 49 40 p 63 64 54
p 47 50 51 p 64 69 47 p 63 67 54
p 59 63 42 p 56 61 41 p 41 44 72
p 39 42 45 p 56 63 44 p 63 73 42
r 50 47 49 r 55 48 46 r 38 36 51
;
proc factor data=Schools score outstat=Scores noprint;
   var english math biology;
run;
proc score data=schools score=Scores out=New;
   var english math biology;
   id type;
run;
title 'OUTSTAT= Data Set from PROC FACTOR';
proc print data=Scores;
run;
title 'First Two Observations of the OUT= Data Set from PROC SCORE';
proc print data=New(obs=2);
run;
title 'All';
proc print data=New;
   format Factor1 12.8;
run;
title 'Two factors';
data T; input a b c d @@; datalines;
1 2 3 1 2 1 4 3 3 4 2 2 4 3 5 5 5 6 1 4 6 5 6 2 7 8 3 6 8 7 7 8
;
proc factor data=T score outstat=TS n=2 noprint; var a b c d; run;
proc print data=TS; format a b c d 12.8; run;
proc score data=T score=TS out=TO; var a b c d; run;
proc print data=TO; format Factor1 Factor2 12.8; run;
