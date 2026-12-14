/* S154 physical pp.8593–8595. Two RESTRICT statements after one MODEL in the
   same RUN group BOTH apply (real SAS 9.4; the guide's "each
   RESTRICT replaces any previous" holds only across RUN groups).
   Independent calculation: x=z=0 leaves y=b0, b0=10, SSE=SST=56, df 3,
   MSE 56/3, var(b0)=MSE/4=14/3. Slopes X'X=[[10,8],[8,10]], X'r=(22,14):
   lambda=(22,14), var(lambda)=MSE*diag(10,10), SE=sqrt(560/3)=13.66260.
   SAS prints roundoff for the fixed slopes (4.50257E-16, SE 0, Infty) and
   model SS 1.42109E-14; the exact values are 0 with 0/0 t (see contracts). */
ods graphics off;
data sample;
input x z y;
datalines;
-2 -1 6
-1 -2 8
1 2 10
2 1 16
;
proc reg data=sample outest=est covout;
model y=x z;
restrict x=0;
restrict z=0;
run;
quit;
data _null_;
  file print;
set est;
put _TYPE_ _NAME_ Intercept 8.5 x 8.5 z 8.5 _RMSE_ 8.5;
run;
