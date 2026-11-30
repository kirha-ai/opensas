/* STAT-DATASET-007: PROC REG OUTSSCP= writes a TYPE=SSCP data set (S154
 * Appendix A "TYPE=SSCP Data Sets", Example A.4 / Figure A.5). Expected lines
 * come from one SAS 9.4 run of this exact program. Invented data.
 * Pinned: member TYPE/label, descriptor (_TYPE_ $8, _NAME_ $max(9,longest)
 * labelled Variable, Intercept labelled Intercept, labels kept, formats
 * dropped), variable order (regressors then dependent per MODEL, first
 * appearance, VAR variables last), listwise deletion of missing values,
 * WEIGHT (N = count), FREQ (N = sum), BY, NOINT.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
data a;
 input g x z y w;
 datalines;
1 1 1 4 1
1 2 1 6 2
1 3 2 7 1
1 4 1 9 1
1 5 3 13 2
2 6 2 12 1
2 7 4 17 1
2 8 3 19 2
2 9 5 20 1
2 10 . 23 1
;
run;
proc reg data=a outsscp=s1 noprint; model y=z x; run; quit;
proc reg data=a outsscp=s2 noprint; model y=x; model z=y w; run; quit;
proc reg data=a outsscp=s3 noprint; model y=x / noint; run; quit;
proc reg data=a outsscp=s4 noprint; weight w; model y=x; run; quit;
proc reg data=a outsscp=s5 noprint; by g; model y=x; run; quit;
proc reg data=a outsscp=s6 noprint; freq w; model y=x; run; quit;
proc reg data=a outsscp=s7 noprint; var w; model y=x; run; quit;
data l; set a; label x='Ex lab'; format y 6.2; longername12=z; run;
proc reg data=l outsscp=s8 noprint; model y=x longername12; run; quit;
%macro dump(ds);
data _l;
  length t $8 l $40 line $200;
  d = open("&ds"); t = attrc(d, 'TYPE'); l = attrc(d, 'LABEL'); n = attrn(d, 'NOBS');
  line = catx('|', "&ds", t, l, n); output;
  do i = 1 to attrn(d, 'NVARS');
    line = catx('|', '-', varname(d, i), vartype(d, i), varlen(d, i), varlabel(d, i), varfmt(d, i)); output;
  end;
  rc = close(d);
  keep line;
run;
proc append base=lines data=_l; run;
data _l;
  length line $200;
  set &ds;
  line = catx('|', of _character_, of _numeric_);
  keep line;
run;
proc append base=lines data=_l; run;
%mend;
%dump(s1) %dump(s2) %dump(s3) %dump(s4) %dump(s5) %dump(s6) %dump(s7) %dump(s8)
data _null_; file print; set lines; put line; run;
