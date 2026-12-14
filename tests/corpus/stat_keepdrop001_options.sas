/* STAT-KEEPDROP-001: KEEP=/DROP=/RENAME= data set options on output and input
 * sets, alone and with KEEP/DROP/RENAME statements, in either order. Column
 * sets and log-line counts come from SAS 9.4 runs: keep= AND NOT
 * drop= on both sides, keep=/drop= see the old names; on a DATA-step output set
 * a keep= name drop= also lists warns once per occurrence, and so does a
 * rename= of a variable the set does not carry (also PROC SORT OUT=) or a name
 * the step held but did not write (statement-dropped, end=/in= temp); an
 * input set and a PROC output set stay silent on keep=/drop= overlap.
 * Invented data.
 */
data src; x=1; a=2; y=3; run;
data c15(keep=x a y drop=a); x=1; a=2; y=3; run;
data c16(drop=a keep=x a y); x=1; a=2; y=3; run;
data c17(keep=x a y); x=1; a=2; y=3; drop a; run;
data c18(drop=a); x=1; a=2; y=3; keep x a y; run;
data c19(keep=x y); x=1; a=2; y=3; drop a; run;
data c20(keep=x a); x=1; a=2; y=3; keep x y; run;
data c21(keep=x a rename=(a=b)); x=1; a=2; y=3; run;
data c22(rename=(a=b) keep=b x); x=1; a=2; y=3; run;
data c23(keep=x a y drop=a rename=(a=b)); x=1; a=2; y=3; run;
data c24(drop=a rename=(a=b)); x=1; a=2; y=3; run;
data c25(keep=x x y drop=a a); x=1; a=2; y=3; run;
data c26(keep=b x); x=1; a=2; y=3; rename a=b; run;
data c27(drop=a); x=1; a=2; y=3; rename a=b; run;
data c37(keep=x a); set src; drop a; run;
data p11(keep=x a) q11; x=1; a=2; y=3; drop a; run;
data q05(keep=x i); do i=1 to 2; x=i; end; drop i; run;
data q12(keep=x a a drop=a); x=1; a=2; y=3; run;
data q13(drop=a rename=(a=b a=c)); x=1; a=2; y=3; run;
data q14(drop=e); set src end=e; run;
data q15(keep=x e); set src end=e; run;
data q16(drop=f); set src(in=f); run;
data q22(keep=x a y); x=1; a=2; y=3; keep x a y; drop a; run;
data r01(rename=(e=last)); set src end=e; run;
proc sort data=src out=q21(keep=x a drop=a); by x; run;
proc sort data=src out=r03(drop=a rename=(a=b)); by x; run;
proc sort data=src out=r04(keep=x rename=(a=b)); by x; run;
data c28; set src(keep=x a y drop=a); run;
data c29; set src(drop=a keep=x a y); run;
data c31; set src(rename=(a=b) keep=a x); run;
data c32; set src(keep=x a drop=x a); run;
data c33; set src(keep=x a y); drop a; run;
data c34; set src(keep=x x a drop=a a); run;
data c35; set src(keep=x a rename=(a=b)); keep x b; run;
data c36; set src(keep=x a rename=(a=b)); keep x a; run;
data q17; set src(in=f); keep x f; run;
data q18; set src(in=f); drop f; run;
data _null_; file print; set c15; put "c15 " x= a= b= y=; run;
data _null_; file print; set c16; put "c16 " x= a= b= y=; run;
data _null_; file print; set c17; put "c17 " x= a= b= y=; run;
data _null_; file print; set c18; put "c18 " x= a= b= y=; run;
data _null_; file print; set c19; put "c19 " x= a= b= y=; run;
data _null_; file print; set c20; put "c20 " x= a= b= y=; run;
data _null_; file print; set c21; put "c21 " x= a= b= y=; run;
data _null_; file print; set c22; put "c22 " x= a= b= y=; run;
data _null_; file print; set c23; put "c23 " x= a= b= y=; run;
data _null_; file print; set c24; put "c24 " x= a= b= y=; run;
data _null_; file print; set c25; put "c25 " x= a= b= y=; run;
data _null_; file print; set c26; put "c26 " x= a= b= y=; run;
data _null_; file print; set c27; put "c27 " x= a= b= y=; run;
data _null_; file print; set c37; put "c37 " x= a= b= y=; run;
data _null_; file print; set p11; put "p11 " x= a= b= y=; run;
data _null_; file print; set q11; put "q11 " x= a= b= y=; run;
data _null_; file print; set q05; put "q05 " x= a= b= y=; run;
data _null_; file print; set q12; put "q12 " x= a= b= y=; run;
data _null_; file print; set q13; put "q13 " x= a= b= y=; run;
data _null_; file print; set q14; put "q14 " x= a= b= y=; run;
data _null_; file print; set q15; put "q15 " x= a= b= y=; run;
data _null_; file print; set q16; put "q16 " x= a= b= y=; run;
data _null_; file print; set q22; put "q22 " x= a= b= y=; run;
data _null_; file print; set r01; put "r01 " x= a= b= y=; run;
data _null_; file print; set q21; put "q21 " x= a= b= y=; run;
data _null_; file print; set r03; put "r03 " x= a= b= y=; run;
data _null_; file print; set r04; put "r04 " x= a= b= y=; run;
data _null_; file print; set c28; put "c28 " x= a= b= y=; run;
data _null_; file print; set c29; put "c29 " x= a= b= y=; run;
data _null_; file print; set c31; put "c31 " x= a= b= y=; run;
data _null_; file print; set c32; put "c32 " x= a= b= y=; run;
data _null_; file print; set c33; put "c33 " x= a= b= y=; run;
data _null_; file print; set c34; put "c34 " x= a= b= y=; run;
data _null_; file print; set c35; put "c35 " x= a= b= y=; run;
data _null_; file print; set c36; put "c36 " x= a= b= y=; run;
data _null_; file print; set q17; put "q17 " x= a= b= y=; run;
data _null_; file print; set q18; put "q18 " x= a= b= y=; run;
data _null_; file print; set q05; put "q05 " i=; run;
