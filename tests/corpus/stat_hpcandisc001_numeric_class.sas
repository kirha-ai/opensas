/* expect-rc: 1
   STAT-HPCANDISC-001: numeric CLASS variable, no VAR statement (all other numeric variables), OUT= without NCAN=.
   Data invented (D-011). Expected listing: SAS 9.4 / STAT 15.4 output of
   this program (TCoef/PCoef are excluded, owned by STAT-HPCANDISC-005),
   with the truthful opensas thread count (1). rc 1: the WARNINGs below. */
options nodate nonumber nocenter linesize=160 pagesize=max;
data t; length g $1;
g='A'; x1=1; x2=2; x3=3; w=1; f=1; output;
g='A'; x1=2; x2=3; x3=1; w=2; f=2; output;
g='A'; x1=3; x2=5; x3=4; w=1; f=1; output;
g='A'; x1=4; x2=4; x3=6; w=0; f=1; output;
g='B'; x1=5; x2=1; x3=2; w=1; f=1; output;
g='B'; x1=6; x2=3; x3=3; w=3; f=0.5; output;
g='B'; x1=7; x2=2; x3=5; w=1; f=2.7; output;
g='B'; x1=8; x2=6; x3=1; w=-1; f=1; output;
g='C'; x1=2; x2=7; x3=7; w=1; f=1; output;
g='C'; x1=3; x2=8; x3=5; w=.; f=1; output;
g='C'; x1=4; x2=9; x3=9; w=1; f=.; output;
g='C'; x1=5; x2=6; x3=8; w=2; f=1; output;
g='C'; x1=6; x2=9; x3=6; w=1; f=1; output;
g=' '; x1=3; x2=4; x3=5; w=1; f=1; output;
g='A'; x1=.; x2=4; x3=5; w=1; f=1; output;
run;

title 'P4 no var numeric class, out no ncan';
data t4; set t; k = (g='A') + 2*(g='B') + 3*(g='C'); if g=' ' then k=.; drop g; run;
proc hpcandisc data=t4 out=o4; ods exclude tcoef pcoef;
class k;
run;
