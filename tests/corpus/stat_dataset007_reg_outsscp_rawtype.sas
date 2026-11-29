/* STAT-DATASET-007 x STAT-DATASET-004: PROC REG reads a TYPE=CSSCP or
 * TYPE=DISTANCE member as raw observations, so its OUTSSCP= member holds the
 * raw-row crossproducts (TYPE=SSCP). Expected lines come from one SAS 9.4 run
 * of this exact program. Invented data.
 */
data c(type=csscp); input x y; datalines;
1 4
2 6
3 7
4 9
;
data d(type=distance); input x y; datalines;
1 4
2 6
3 7
;
proc reg data=c outsscp=s1 noprint; model y=x; run; quit;
proc reg data=d outsscp=s2 noprint; model y=x; run; quit;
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
%dump(s1) %dump(s2)
data _null_; file print; set lines; put line; run;
