/* expect-rc: 2
 * STAT-HPQUANTSELECT-001: valid PROC HPQUANTSELECT features owned by later
 * tickets fail visibly (D-009 gap) before any listing text: SELECTION,
 * OUTPUT, PARTITION, CODE, PERFORMANCE NTHREADS=4 / DETAILS, FMTLIBXML=,
 * MODEL NOINT / SPARSITY / INCLUDE=, several QUANTILE= levels, CLASS
 * options, crossed effects, bare NOCLPRINT with CLASS. Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data q;
input y x c $;
datalines;
1 1 a
3 2 b
2 3 a
5 4 b
4 5 a
6 6 b
;
run;
proc hpquantselect data=q; model y = x; selection method=forward; run;
proc hpquantselect data=q; model y = x; output out=o p=p; run;
proc hpquantselect data=q; model y = x; partition fraction(test=0.3); run;
proc hpquantselect data=q; model y = x; code file='score.sas'; run;
proc hpquantselect data=q; model y = x; performance nthreads=4; run;
proc hpquantselect data=q; model y = x; performance details; run;
proc hpquantselect data=q fmtlibxml=fx; model y = x; run;
proc hpquantselect data=q; model y = x / noint; run;
proc hpquantselect data=q; model y = x / sparsity(iid); run;
proc hpquantselect data=q; model y = x / include=1; run;
proc hpquantselect data=q; model y = x / quantile=0.25 0.75; run;
proc hpquantselect data=q; class c(ref='a'); model y = x c; run;
proc hpquantselect data=q; model y = x*x; run;
proc hpquantselect data=q noclprint; class c; model y = x c; run;
