/* GAP-sysinfometa: PROC RANK FRACTION, PERCENT, NPLUS1, NORMAL=BLOM|TUKEY|VW
   and SAVAGE. Expected values from SAS 9.4 runs: FRACTION/PERCENT/NPLUS1
   default to TIES=HIGH and divide by the nonmissing count (the number of
   distinct values under TIES=DENSE); a tie in a normal or Savage score takes
   the mean of its positions' scores (TIES=MEAN), the low or high position's
   score, or the dense rank's score among the distinct values. */
data d;
  input g $ h $ k x y;
  label x='Score X';
  format x 6.2;
  datalines;
a p 1 1 10
a q 2 2 20
b p 1 3 30
b q 1 4 40
b q 2 5 50
a p 2 6 60
a p 3 6 70
b q 3 . 80
;
proc rank data=d out=r1 fraction;
  var x y; ranks fx fy;
run;
proc print data=r1; run;
proc rank data=d out=r2 percent;
  var x; ranks px;
run;
proc print data=r2; run;
proc rank data=d out=r3 nplus1 ties=low;
  var x; ranks nx;
run;
proc print data=r3; run;
proc rank data=d out=r4 normal=blom;
  var x; ranks bx;
run;
proc print data=r4; run;
proc rank data=d out=r5 normal=tukey descending;
  var x; ranks tx;
run;
proc print data=r5; run;
proc rank data=d out=r6 normal=vw;
  var x; ranks vx;
run;
proc print data=r6; run;
proc rank data=d out=r7 savage;
  var x; ranks sx;
run;
proc print data=r7; run;
proc rank data=d out=r8 fraction;
  var x;
run;
proc print data=r8; run;
proc rank data=d out=r9 normal=blom ties=high;
  var x; ranks bx;
run;
proc print data=r9; run;
proc rank data=d out=r10 savage ties=low;
  var x; ranks sx;
run;
proc print data=r10; run;
proc rank data=d out=r11 fraction ties=dense;
  var x; ranks fx;
run;
proc print data=r11; run;
proc rank data=d out=r12 fraction ties=mean;
  var x; ranks fx;
run;
proc print data=r12; run;
proc rank data=d out=r13 normal=blom ties=dense;
  var x; ranks bx;
run;
proc print data=r13; run;
proc rank data=d out=r14 savage ties=dense;
  var x; ranks bx;
run;
proc print data=r14; run;
proc rank data=d out=r15 percent descending ties=low;
  var x; ranks px;
run;
proc print data=r15; run;
proc sort data=d out=ds; by g; run;
proc rank data=ds out=r16 nplus1;
  by g;
  var x; ranks nx;
run;
proc print data=r16; run;
proc rank data=d out=r17 nplus1 ties=dense;
  var x; ranks gx;
run;
proc print data=r17; run;
proc rank data=d out=r18 normal=vw ties=low;
  var x; ranks gx;
run;
proc print data=r18; run;
data _null_;
  set r1(obs=1);
  length t $ 40;
  t = vlabel(fx); put 'fx label: ' t;
  t = vlabel(x); put 'x label: ' t;
run;
