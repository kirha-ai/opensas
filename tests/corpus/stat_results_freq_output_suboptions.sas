/* PROC FREQ OUTPUT statement with analysis suboptions (Base SAS Procedures
   Guide: Statistical Procedures, FREQ, OUTPUT Statement pp. 90-101 and
   "Contents of the OUTPUT Statement Output Data Set" pp. 236-237):
   - PLCORR with CL and with TEST PLCORR (limits, Z, one- and two-sided
     p-values, LR chi-square);
   - a measure requested by TEST without the MEASURES option is written like
     any other; the odds ratio and relative risks still need MEASURES/RELRISK;
   - RISKDIFF: CL=, tests and METHOD= leave the variables unchanged, CORRECT
     corrects the Wald limits, NORISKS keeps the difference of the analysed
     column in the RISKDIFF group;
   - BINOMIAL: LEVEL=, P=, VAR=SAMPLE, CORRECT, and one limit pair per CL=
     type in a fixed order (Wald, exact, Agresti-Coull, Blaker, Jeffreys,
     likelihood ratio, logit, mid-p, Wilson).
   Every line of the expected output is real SAS 9.4 M9 output. The Blaker,
   likelihood-ratio and mid-p limits are compared to six decimals (SAS stops
   their iterations near 1e-8), and the polychoric p-values to twelve
   decimals (SAS evaluates a normal tail of 1.8e-9 to about seven digits).
   Invented counts. */
options nodate nonumber linesize=200 pagesize=max;
title;
data t22; input r c n @@; datalines;
1 1 12 1 2 5 2 1 7 2 2 16
;
data t33; input a b n @@; datalines;
1 1 10 1 2 4 1 3 2 2 1 3 2 2 9 2 3 5 3 1 1 3 2 6 3 3 11
;
data t23; input r d n @@; datalines;
1 1 9 1 2 7 1 3 3 2 1 4 2 2 8 2 3 12
;
data st; input s r c n @@; datalines;
1 1 1 12 1 1 2 5 1 2 1 7 1 2 2 16 2 1 1 9 2 1 2 8 2 2 1 4 2 2 2 13
;
data st3; input s a b n @@; datalines;
1 1 1 10 1 1 2 4 1 1 3 2 1 2 1 3 1 2 2 9 1 2 3 5 1 3 1 1 1 3 2 6 1 3 3 11
2 1 1 8 2 1 2 5 2 1 3 3 2 2 1 4 2 2 2 7 2 2 3 6 2 3 1 2 2 3 2 5 2 3 3 9
;
data one; input x n @@; datalines;
1 14 2 9 3 7
;
%macro names(ds, tag);
proc contents data=&ds out=_c(keep=varnum name label) noprint; run;
proc sort data=_c; by varnum; run;
data _null_; file print; set _c; put "&tag " name +(-1) '=' label; run;
%mend;

proc freq data=t33 noprint; weight n; tables a*b / plcorr; test plcorr; output out=o1 plcorr; run;
%names(o1, A)
data _null_; file print; set o1;
  put 'A ' (_plcorr_ e_plcorr l_plcorr u_plcorr z_plcorr pl_plcorr lr_plcorr) (+1 best12.) (pr_plcorr p2_plcorr) (+1 14.12);
  put 'A ' (plr_plcorr) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / plcorr; test plcorr; output out=o2 plcorr; run;
%names(o2, B)
data _null_; file print; set o2;
  put 'B ' (_plcorr_ e_plcorr l_plcorr u_plcorr z_plcorr pl_plcorr lr_plcorr) (+1 best12.) (pr_plcorr p2_plcorr) (+1 14.12);
  put 'B ' (plr_plcorr) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / measures plcorr cl; test plcorr gamma; output out=o3 measures plcorr; run;
%names(o3, C)
data _null_; file print; set o3;
  put 'C ' (n _gamma_ e_gamma l_gamma u_gamma e0_gamma z_gamma pl_gamma pr_gamma) (+1 best12.);
  put 'C ' (p2_gamma _kentb_ e_kentb l_kentb u_kentb _stutc_ e_stutc l_stutc u_stutc) (+1 best12.);
  put 'C ' (_smdcr_ e_smdcr l_smdcr u_smdcr _smdrc_ e_smdrc l_smdrc u_smdrc _pcorr_) (+1 best12.);
  put 'C ' (e_pcorr l_pcorr u_pcorr _scorr_ e_scorr l_scorr u_scorr _plcorr_ e_plcorr) (+1 best12.);
  put 'C ' (l_plcorr u_plcorr z_plcorr pl_plcorr lr_plcorr plr_plcorr _lamcr_) (+1 best12.) (pr_plcorr p2_plcorr) (+1 14.12);
  put 'C ' (e_lamcr l_lamcr u_lamcr _lamrc_ e_lamrc l_lamrc u_lamrc _lamdas_ e_lamdas) (+1 best12.);
  put 'C ' (l_lamdas u_lamdas _ucr_ e_ucr l_ucr u_ucr _urc_ e_urc l_urc) (+1 best12.);
  put 'C ' (u_urc _u_ e_u l_u u_u) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / plcorr cl; output out=o4 plcorr; run;
%names(o4, D)
data _null_; file print; set o4;
  put 'D ' (_plcorr_ e_plcorr l_plcorr u_plcorr) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b; test gamma; output out=o5 gamma; run;
%names(o5, E)
data _null_; file print; set o5;
  put 'E ' (_gamma_ e_gamma l_gamma u_gamma e0_gamma z_gamma pl_gamma pr_gamma p2_gamma) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b; test kentb scorr; output out=o6 measures; run;
%names(o6, F)
data _null_; file print; set o6;
  put 'F ' (n _gamma_ e_gamma _kentb_ e_kentb l_kentb u_kentb e0_kentb z_kentb) (+1 best12.);
  put 'F ' (pl_kentb pr_kentb p2_kentb _stutc_ e_stutc _smdcr_ e_smdcr _smdrc_ e_smdrc) (+1 best12.);
  put 'F ' (_pcorr_ e_pcorr _scorr_ e_scorr l_scorr u_scorr e0_scorr z_scorr pl_scorr) (+1 best12.);
  put 'F ' (pr_scorr p2_scorr _lamcr_ e_lamcr _lamrc_ e_lamrc _lamdas_ e_lamdas _ucr_) (+1 best12.);
  put 'F ' (e_ucr _urc_ e_urc _u_ e_u) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b; test smdcr; output out=o7 kentb; run;
%names(o7, G)
data _null_; file print; set o7;
  put 'G ' (_kentb_ e_kentb) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c; test gamma; output out=o8 measures relrisk; run;
%names(o8, H)
data _null_; file print; set o8;
  put 'H ' (n _gamma_ e_gamma l_gamma u_gamma e0_gamma z_gamma pl_gamma pr_gamma) (+1 best12.);
  put 'H ' (p2_gamma _kentb_ e_kentb _stutc_ e_stutc _smdcr_ e_smdcr _smdrc_ e_smdrc) (+1 best12.);
  put 'H ' (_pcorr_ e_pcorr _scorr_ e_scorr _lamcr_ e_lamcr _lamrc_ e_lamrc _lamdas_) (+1 best12.);
  put 'H ' (e_lamdas _ucr_ e_ucr _urc_ e_urc _u_ e_u) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(cl=(newcombe mn)); output out=o9 riskdiff; run;
%names(o9, I)
data _null_; file print; set o9;
  put 'I ' (n _rsk11_ e_rsk11 l_rsk11 u_rsk11 xl_rsk11 xu_rsk11 _rsk21_ e_rsk21) (+1 best12.);
  put 'I ' (l_rsk21 u_rsk21 xl_rsk21 xu_rsk21 _rsk1_ e_rsk1 l_rsk1 u_rsk1 xl_rsk1) (+1 best12.);
  put 'I ' (xu_rsk1 _rdif1_ e_rdif1 l_rdif1 u_rdif1 _rsk12_ e_rsk12 l_rsk12 u_rsk12) (+1 best12.);
  put 'I ' (xl_rsk12 xu_rsk12 _rsk22_ e_rsk22 l_rsk22 u_rsk22 xl_rsk22 xu_rsk22 _rsk2_) (+1 best12.);
  put 'I ' (e_rsk2 l_rsk2 u_rsk2 xl_rsk2 xu_rsk2 _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(correct); output out=o10 riskdiff; run;
%names(o10, J)
data _null_; file print; set o10;
  put 'J ' (n _rsk11_ e_rsk11 l_rsk11 u_rsk11 xl_rsk11 xu_rsk11 _rsk21_ e_rsk21) (+1 best12.);
  put 'J ' (l_rsk21 u_rsk21 xl_rsk21 xu_rsk21 _rsk1_ e_rsk1 l_rsk1 u_rsk1 xl_rsk1) (+1 best12.);
  put 'J ' (xu_rsk1 _rdif1_ e_rdif1 l_rdif1 u_rdif1 _rsk12_ e_rsk12 l_rsk12 u_rsk12) (+1 best12.);
  put 'J ' (xl_rsk12 xu_rsk12 _rsk22_ e_rsk22 l_rsk22 u_rsk22 xl_rsk22 xu_rsk22 _rsk2_) (+1 best12.);
  put 'J ' (e_rsk2 l_rsk2 u_rsk2 xl_rsk2 xu_rsk2 _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(equiv margin=.2); output out=o11 riskdiff; run;
%names(o11, K)
data _null_; file print; set o11;
  put 'K ' (n _rsk11_ e_rsk11 l_rsk11 u_rsk11 xl_rsk11 xu_rsk11 _rsk21_ e_rsk21) (+1 best12.);
  put 'K ' (l_rsk21 u_rsk21 xl_rsk21 xu_rsk21 _rsk1_ e_rsk1 l_rsk1 u_rsk1 xl_rsk1) (+1 best12.);
  put 'K ' (xu_rsk1 _rdif1_ e_rdif1 l_rdif1 u_rdif1 _rsk12_ e_rsk12 l_rsk12 u_rsk12) (+1 best12.);
  put 'K ' (xl_rsk12 xu_rsk12 _rsk22_ e_rsk22 l_rsk22 u_rsk22 xl_rsk22 xu_rsk22 _rsk2_) (+1 best12.);
  put 'K ' (e_rsk2 l_rsk2 u_rsk2 xl_rsk2 xu_rsk2 _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks column=2 cl=wald); output out=o12 riskdiff; run;
%names(o12, L)
data _null_; file print; set o12;
  put 'L ' (n _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks); output out=o13 riskdiff rdif2; run;
%names(o13, M)
data _null_; file print; set o13;
  put 'M ' (n _rdif1_ e_rdif1 l_rdif1 u_rdif1 _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(correct column=2 cl=newcombe(correct)); output out=o14 riskdiff; run;
%names(o14, N)
data _null_; file print; set o14;
  put 'N ' (n _rsk11_ e_rsk11 l_rsk11 u_rsk11 xl_rsk11 xu_rsk11 _rsk21_ e_rsk21) (+1 best12.);
  put 'N ' (l_rsk21 u_rsk21 xl_rsk21 xu_rsk21 _rsk1_ e_rsk1 l_rsk1 u_rsk1 xl_rsk1) (+1 best12.);
  put 'N ' (xu_rsk1 _rdif1_ e_rdif1 l_rdif1 u_rdif1 _rsk12_ e_rsk12 l_rsk12 u_rsk12) (+1 best12.);
  put 'N ' (xl_rsk12 xu_rsk12 _rsk22_ e_rsk22 l_rsk22 u_rsk22 xl_rsk22 xu_rsk22 _rsk2_) (+1 best12.);
  put 'N ' (e_rsk2 l_rsk2 u_rsk2 xl_rsk2 xu_rsk2 _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial(level=2); output out=o15 binomial; run;
%names(o15, O)
data _null_; file print; set o15;
  put 'O ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'O ' (pl_bin pr_bin p2_bin) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial(p=.3); output out=o16 binomial; run;
%names(o16, P)
data _null_; file print; set o16;
  put 'P ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'P ' (pl_bin pr_bin p2_bin) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial(correct); output out=o17 binomial; run;
%names(o17, Q)
data _null_; file print; set o17;
  put 'Q ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'Q ' (pl_bin pr_bin p2_bin) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial(var=sample); output out=o18 binomial; run;
%names(o18, R)
data _null_; file print; set o18;
  put 'R ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'R ' (pl_bin pr_bin p2_bin) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial(level='2' p=.4 cl=wilson(correct)); output out=o19 binomial; run;
%names(o19, S)
data _null_; file print; set o19;
  put 'S ' (n _bin_ e_bin l_w_bin u_w_bin e0_bin z_bin pl_bin pr_bin) (+1 best12.);
  put 'S ' (p2_bin) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial(cl=(wilson midp logit lr jeffreys blaker ac exact wald)); output out=o20 binomial; run;
%names(o20, T)
data _null_; file print; set o20;
  put 'T ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin l_ac_bin u_ac_bin) (+1 best12.);
  put 'T ' (l_j_bin u_j_bin l_lg_bin u_lg_bin) (+1 best12.) (l_bk_bin u_bk_bin l_lr_bin u_lr_bin l_mp_bin) (+1 10.6);
  put 'T ' (l_w_bin u_w_bin e0_bin z_bin pl_bin pr_bin p2_bin) (+1 best12.) (u_mp_bin) (+1 10.6);
run;

proc freq data=one noprint; weight n; tables x / binomial(level=3 p=.3); output out=o21 binomial; run;
%names(o21, U)
data _null_; file print; set o21;
  put 'U ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'U ' (pl_bin pr_bin p2_bin) (+1 best12.);
run;

proc freq data=st noprint; weight n; by s; tables r / binomial(level='2'); output out=o22 binomial; run;
%names(o22, V)
data _null_; file print; set o22;
  put 'V ' (s n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin) (+1 best12.);
  put 'V ' (z_bin pl_bin pr_bin p2_bin) (+1 best12.);
run;
