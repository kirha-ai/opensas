/* PROC FREQ OUTPUT statement beyond CHISQ (Base SAS Procedures Guide:
   Statistical Procedures, FREQ, OUTPUT Statement pp. 90-101 and "Contents of
   the OUTPUT Statement Output Data Set" pp. 236-237): MEASURES and its
   members, RELRISK, the single chi-square statistics, AGREE, CMH, TREND, JT,
   ALL, RISKDIFF with its members, BINOMIAL, and the test variables a TEST
   statement adds to a measure or kappa (limits, E0_, Z_, PL_, PR_, P2_). Variable order is fixed by SAS and independent of the order of the
   options; a multiway request adds one summary observation whose stratum
   variable is missing. Every line of the expected output is real SAS 9.4 M9
   output. Invented counts. */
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
%macro names(ds, tag);
proc contents data=&ds out=_c(keep=varnum name label) noprint; run;
proc sort data=_c; by varnum; run;
data _null_; file print; set _c; put "&tag " name +(-1) '=' label; run;
%mend;

proc freq data=t22 noprint; weight n; tables r*c / chisq measures cl;
  output out=o1 measures; run;
%names(o1, A)
data _null_; file print; set o1;
  put 'A ' n 4. (_gamma_ e_gamma l_gamma u_gamma _kentb_ _stutc_ _smdcr_ _smdrc_ _pcorr_ _scorr_) (+1 best12.);
  put 'A ' (_lamcr_ _lamrc_ _lamdas_ _ucr_ _urc_ _u_ e_u _rror_ l_rror u_rror _rrc1_ _rrc2_) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq;
  output out=o2 cramv contgy phi mhchi ajchi lrchi pchi fisher; run;
%names(o2, B)
data _null_; file print; set o2;
  put 'B ' (_pchi_ df_pchi p_pchi _lrchi_ p_lrchi _ajchi_ p_ajchi _mhchi_ p_mhchi) (+1 best12.);
  put 'B ' (xpl_fish xpr_fish xp2_fish _phi_ _contgy_ _cramv_) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / all; output out=o3 all; run;
data _null_; file print; set o3;
  put 'C ' s 2. n 4. (_pchi_ _ajchi_ xp2_fish _gamma_ e_gamma _rror_ l_rror u_rror) (+1 best12.);
  put 'C ' (_cmhcor_ df_cmhco p_cmhcor _cmhrms_ _cmhga_ _mhor_ l_mhor u_mhor _lgor_) (+1 best12.);
  put 'C ' (_mhrrc1_ _lgrrc1_ _mhrrc2_ _lgrrc2_ u_lgrrc2 _bdchi_ df_bdchi p_bdchi) (+1 best12.);
run;

proc freq data=st3 noprint; weight n; tables s*a*b / agree; output out=o4 agree; run;
%names(o4, D)
data _null_; file print; set o4;
  put 'D ' s 2. n 4. (_tsymm_ df_tsymm p_tsymm _kappa_ e_kappa l_kappa u_kappa _wtkap_ e_wtkap) (+1 best12.);
  put 'D ' (_eqkap_ df_eqkap p_eqkap _eqwkp_ df_eqwkp p_eqwkp) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / agree; output out=o5 agree; run;
data _null_; file print; set o5;
  put 'E ' s 2. n 4. (_mcnem_ p_mcnem _kappa_ e_kappa _eqkap_ p_eqkap _cochq_ df_cochq p_cochq) (+1 best12.);
run;

proc freq data=t23 noprint; weight n; tables r*d / trend jt; output out=o6 jt trend; run;
%names(o6, F)
data _null_; file print; set o6;
  put 'F ' (_trend_ df_trend pl_trend pr_trend p2_trend _jt_ z_jt pl_jt pr_jt p2_jt) (+1 best12.);
run;

/* Options in reverse order, single statistics next to groups. */
proc freq data=t33 noprint; weight n; tables a*b / chisq measures agree cmh jt;
  output out=o7 jt cmhcor kappa gamma pchi nmiss n; run;
%names(o7, G)
data _null_; file print; set o7;
  put 'G ' n 4. nmiss 3. (_pchi_ _gamma_ _jt_ _kappa_ _cmhcor_ p_cmhcor) (+1 best12.);
run;

/* GAMMA is not computed without MEASURES: SAS warns and keeps the rest. */
proc freq data=t22 noprint; weight n; tables r*c / chisq; output out=o8 gamma pchi; run;
%names(o8, H)

/* BY groups and a 2x3 table: no 2x2-only variables. */
proc freq data=st noprint; weight n; by s; tables r*c / measures; output out=o9 gamma or n; run;
data _null_; file print; set o9;
  put 'I ' s 2. n 4. (_gamma_ e_gamma _rror_ l_rror u_rror) (+1 best12.);
run;
proc freq data=t23 noprint; weight n; tables r*d / measures cmh1; output out=o10 relrisk cmh1 smdcr; run;
%names(o10, J)

/* Risks and risk differences: Wald and exact (Clopper-Pearson) limits. */
proc freq data=t22 noprint; weight n; tables r*c / riskdiff; output out=o11 riskdiff; run;
%names(o11, K)
data _null_; file print; set o11;
  put 'K ' n 4. (_rsk11_ e_rsk11 l_rsk11 u_rsk11 xl_rsk11 xu_rsk11 _rsk21_ _rsk1_ xl_rsk1) (+1 best12.);
  put 'K ' (_rdif1_ e_rdif1 l_rdif1 u_rdif1 _rsk12_ _rsk22_ _rsk2_ xu_rsk2 _rdif2_ l_rdif2) (+1 best12.);
run;
proc freq data=st noprint; weight n; tables s*r*c / riskdiff relrisk;
  output out=o12 rdif1 risk11 rsk2 riskdiff2 relrisk; run;
%names(o12, L)
data _null_; file print; set o12;
  put 'L ' s 2. n 4. (_rsk11_ xl_rsk11 _rdif1_ u_rdif1 _rsk22_ _rsk2_ _rdif2_ _rror_ _rrc2_) (+1 best12.);
run;

/* One-way table: goodness of fit and the binomial proportion of level 1. */
data one; input x n @@; datalines;
1 14 2 9 3 7
;
proc freq data=one noprint; weight n; tables x / chisq binomial(p=0.4) alpha=0.1;
  output out=o13 bin chisq nmiss n; run;
%names(o13, M)
data _null_; file print; set o13;
  put 'M ' n 4. nmiss 3. (_pchi_ df_pchi p_pchi _bin_ e_bin l_bin u_bin xl_bin xu_bin) (+1 best12.);
  put 'M ' (e0_bin z_bin pl_bin pr_bin p2_bin) (+1 best12.);
run;

/* TEST statement: the tested statistics carry limits and the asymptotic test;
   KENTB is not tested and keeps its two variables. The one-sided p-value is on
   the side of Z. In a multiway request the summary observation leaves the
   test variables missing. */
proc freq data=t33 noprint; weight n; tables a*b / measures agree;
  test kappa wtkap gamma scorr;
  output out=o14 gamma scorr kentb kappa wtkap; run;
%names(o14, N)
data _null_; file print; set o14;
  put 'N ' (_gamma_ e_gamma l_gamma u_gamma e0_gamma z_gamma pl_gamma pr_gamma p2_gamma) (+1 best12.);
  put 'N ' (_kentb_ e_kentb _scorr_ e0_scorr z_scorr p2_scorr) (+1 best12.);
  put 'N ' (_kappa_ e0_kappa z_kappa pl_kappa pr_kappa p2_kappa _wtkap_ e0_wtkap z_wtkap p2_wtkap) (+1 best12.);
run;
proc freq data=st noprint; weight n; tables s*r*c / agree measures;
  test kappa gamma;
  output out=o15 agree gamma; run;
data _null_; file print; set o15;
  put 'O ' s 2. n 4. (_gamma_ l_gamma e0_gamma z_gamma pr_gamma _kappa_ e0_kappa z_kappa pr_kappa p2_kappa _eqkap_) (+1 best12.);
run;

/* Polychoric (tetrachoric for 2x2) correlation and its standard error. */
proc freq data=t33 noprint; weight n; tables a*b / plcorr; output out=o16 plcorr; run;
%names(o16, P)
data _null_; file print; set o16; put 'P ' (_plcorr_ e_plcorr) (+1 best12.); run;
proc freq data=t22 noprint; weight n; tables r*c / measures plcorr; output out=o17 plcorr gamma; run;
data _null_; file print; set o17; put 'Q ' (_gamma_ _plcorr_ e_plcorr) (+1 best12.); run;
