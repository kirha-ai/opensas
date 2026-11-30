/* STAT-DATASET-003: TYPE=CORR producer contract (S154 pp. 10884-10888).
 * Every PROC CORR matrix output is TYPE=CORR with the member label SAS writes
 * (Figure A.2 "Pearson Correlation Matrix"); a DATA step member created with
 * TYPE=CORR (Example A.2) keeps the type and has no label. Expected lines come
 * from one SAS 9.4 run of these statements (plus o1/o2, whose variable order
 * SAS reports as `t n p q` / `x a y b` -- not yet pinned here, see the
 * STAT-DATASET-003 remainder). Data are invented.
 */
data s; input a b c w; datalines;
1 2 5 1
2 1 3 2
3 4 4 1
4 3 1 1
5 6 2 2
;
proc corr data=s noprint outp=p1 outs=s1 outk=k1 outh=h1; var a b c; run;
proc corr data=s noprint outp=p2 cov nocorr; var a b c; run;
proc corr data=s noprint outp=p3 sscp csscp; var a b c; run;
proc corr data=s noprint outp=p4; var a b; with c; run;
proc corr data=s noprint outp=p5; var a b; partial c; run;
proc corr data=s noprint out=p6; var a b; run;
proc corr data=s noprint outp=p7; var a b; weight w; run;
proc corr data=s noprint outp=p8 nomiss; var a b; run;
proc corr data=s noprint outp=p9 alpha; var a b c; run;
proc corr data=s noprint outs=s5 outk=k5; var a b; partial c; run;
data od; input a b c @@; datalines;
1 2 1 2 1 2 3 2 1 1 1 2 2 2 2 3 3 3 1 3 2 2 1 1 3 2 3
;
proc corr data=od noprint polychoric outplc=pc; var a b; run;
proc corr data=od noprint polyserial outpls=ps; with a; var c; run;
data o3; infile cards; length z $3; input a; x=1; datalines;
1
;
data datacorr(type=corr);
   infile cards missover;
   _type_='corr';
   input _Name_ $ Pop School Employ Services House;
   datalines;
Pop        1.00000
School     0.00975   1.00000
;
data _null_;
  file print;
  length ds $8 t $8 l $40 names $60 line $100;
  do ds = 'p1', 's1', 'k1', 'h1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8', 'p9',
        's5', 'k5', 'pc', 'ps', 'datacorr';
    d = open(ds); t = attrc(d, 'TYPE'); l = attrc(d, 'LABEL'); rc = close(d);
    line = catx('|', ds, t, l); put line;
  end;
  do ds = 'o3';
    d = open(ds); names = '';
    do i = 1 to attrn(d, 'NVARS'); names = catx(' ', names, varname(d, i)); end;
    t = attrc(d, 'TYPE'); rc = close(d);
    line = catx('|', ds, t, names); put line;
  end;
  stop;
run;
