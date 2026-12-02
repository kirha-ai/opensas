/* PROC FREQ OUTPUT statement with an EXACT statement (Base SAS Procedures
   Guide: Statistical Procedures, FREQ, OUTPUT Statement pp. 90-101 and
   "Contents of the OUTPUT Statement Output Data Set" pp. 236-237). The exact
   results join their statistics, also under PROC NOPRINT:
   - XP_ for the chi-square tests, McNemar's and the symmetry test;
   - XPL_/XPR_/XP2_ for the directional tests (measures, kappas, trend, JT,
     binomial), which also bring the asymptotic test variables along;
   - XL_/XU_ for the exact odds ratio limits;
   - XPT_ and XMP_ under POINT and MIDP (the binomial test has them before
     XP2_BIN; the Fisher pair appears for any table);
   - XP2_FISH alone for an r x c table under EXACT FISHER;
   - Monte Carlo estimates are not written.
   A one-way table always carries N, and TABLES OR makes the odds ratio
   available without MEASURES or RELRISK. Every line of the expected output
   is real SAS 9.4 M9 output; the exact odds ratio limits are compared to six
   decimals (SAS stops their iteration near 1e-10). Invented counts. */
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

proc freq data=t33 noprint; weight n; tables a*b / chisq; exact pchi; output out=o1 pchi; run;
%names(o1, A)
data _null_; file print; set o1;
  put 'A ' (_pchi_ df_pchi p_pchi xp_pchi) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq; exact pchi lrchi mhchi; output out=o2 chisq; run;
%names(o2, B)
data _null_; file print; set o2;
  put 'B ' (n _pchi_ df_pchi p_pchi xp_pchi _lrchi_ df_lrchi p_lrchi xp_lrchi) (+1 best12.);
  put 'B ' (_mhchi_ df_mhchi p_mhchi xp_mhchi _phi_ _contgy_ _cramv_) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq; exact fisher; output out=o3 fisher; run;
%names(o3, C)
data _null_; file print; set o3;
  put 'C ' (xp2_fish) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq; exact fisher; output out=o4 chisq; run;
%names(o4, D)
data _null_; file print; set o4;
  put 'D ' (n _pchi_ df_pchi p_pchi _lrchi_ df_lrchi p_lrchi _ajchi_ df_ajchi) (+1 best12.);
  put 'D ' (p_ajchi _mhchi_ df_mhchi p_mhchi xpl_fish xpr_fish xp2_fish _phi_ _contgy_) (+1 best12.);
  put 'D ' (_cramv_) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / measures; exact kentb pcorr scorr smdcr smdrc stutc; output out=o5 kentb pcorr scorr smdcr smdrc stutc; run;
%names(o5, E)
data _null_; file print; set o5;
  put 'E ' (_kentb_ e_kentb l_kentb u_kentb e0_kentb z_kentb pl_kentb pr_kentb p2_kentb) (+1 best12.);
  put 'E ' (xpl_kentb xpr_kentb xp2_kentb _stutc_ e_stutc l_stutc u_stutc e0_stutc z_stutc) (+1 best12.);
  put 'E ' (pl_stutc pr_stutc p2_stutc xpl_stutc xpr_stutc xp2_stutc _smdcr_ e_smdcr l_smdcr) (+1 best12.);
  put 'E ' (u_smdcr e0_smdcr z_smdcr pl_smdcr pr_smdcr p2_smdcr xpl_smdcr xpr_smdcr xp2_smdcr) (+1 best12.);
  put 'E ' (_smdrc_ e_smdrc l_smdrc u_smdrc e0_smdrc z_smdrc pl_smdrc pr_smdrc p2_smdrc) (+1 best12.);
  put 'E ' (xpl_smdrc xpr_smdrc xp2_smdrc _pcorr_ e_pcorr l_pcorr u_pcorr e0_pcorr z_pcorr) (+1 best12.);
  put 'E ' (pl_pcorr pr_pcorr p2_pcorr xpl_pcor xpr_pcor xp2_pcor _scorr_ e_scorr l_scorr) (+1 best12.);
  put 'E ' (u_scorr e0_scorr z_scorr pl_scorr pr_scorr p2_scorr xpl_scor xpr_scor xp2_scor) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / agree; exact kappa mcnem; output out=o6 agree; run;
%names(o6, F)
data _null_; file print; set o6;
  put 'F ' (n _mcnem_ p_mcnem xp_mcnem _kappa_ e_kappa l_kappa u_kappa e0_kappa) (+1 best12.);
  put 'F ' (z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp xpr_kapp xp2_kapp) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / agree; exact wtkappa kappa symmetry; output out=o7 agree; run;
%names(o7, G)
data _null_; file print; set o7;
  put 'G ' (n _tsymm_ df_tsymm p_tsymm xp_tsymm _kappa_ e_kappa l_kappa u_kappa) (+1 best12.);
  put 'G ' (e0_kappa z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp xpr_kapp xp2_kapp _wtkap_) (+1 best12.);
  put 'G ' (e_wtkap l_wtkap u_wtkap e0_wtkap z_wtkap pl_wtkap pr_wtkap p2_wtkap xpl_wtka) (+1 best12.);
  put 'G ' (xpr_wtka xp2_wtka) (+1 best12.);
run;

proc freq data=t23 noprint; weight n; tables r*d / trend jt; exact trend jt; output out=o8 trend jt; run;
%names(o8, H)
data _null_; file print; set o8;
  put 'H ' (_trend_ df_trend pl_trend pr_trend p2_trend xpl_tren xpr_tren xp2_tren _jt_) (+1 best12.);
  put 'H ' (z_jt pl_jt pr_jt p2_jt xpl_jt xpr_jt xp2_jt) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk; exact or; output out=o9 relrisk; run;
%names(o9, I)
data _null_; file print; set o9;
  put 'I ' (_rror_ l_rror u_rror _rrc1_ l_rrc1 u_rrc1 _rrc2_) (+1 best12.) (xl_rror xu_rror) (+1 10.6);
  put 'I ' (l_rrc2 u_rrc2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial; exact binomial; output out=o10 binomial; run;
%names(o10, J)
data _null_; file print; set o10;
  put 'J ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'J ' (pl_bin pr_bin p2_bin xpl_bin xpr_bin xp2_bin) (+1 best12.);
run;

proc freq data=one noprint; weight n; tables x / chisq; exact pchi; output out=o11 pchi; run;
%names(o11, K)
data _null_; file print; set o11;
  put 'K ' (n _pchi_ df_pchi p_pchi xp_pchi) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq; exact pchi / point midp; output out=o12 pchi; run;
%names(o12, L)
data _null_; file print; set o12;
  put 'L ' (_pchi_ df_pchi p_pchi xp_pchi xpt_pchi xmp_pchi) (+1 best12.);
run;

proc freq data=one noprint; weight n; tables x / chisq(lrchi); exact lrchi pchi; output out=o13 chisq; run;
%names(o13, M)
data _null_; file print; set o13;
  put 'M ' (n _pchi_ df_pchi p_pchi xp_pchi _lrchi_ df_lrchi p_lrchi xp_lrchi) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq; exact chisq; output out=o14 chisq; run;
%names(o14, N)
data _null_; file print; set o14;
  put 'N ' (n _pchi_ df_pchi p_pchi xp_pchi _lrchi_ df_lrchi p_lrchi xp_lrchi) (+1 best12.);
  put 'N ' (_ajchi_ df_ajchi p_ajchi _mhchi_ df_mhchi p_mhchi xp_mhchi xpl_fish xpr_fish) (+1 best12.);
  put 'N ' (xp2_fish _phi_ _contgy_ _cramv_) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / measures; exact measures; output out=o15 measures; run;
%names(o15, O)
data _null_; file print; set o15;
  put 'O ' (n _gamma_ e_gamma _kentb_ e_kentb _stutc_ e_stutc _smdcr_ e_smdcr) (+1 best12.);
  put 'O ' (_smdrc_ e_smdrc _pcorr_ e_pcorr l_pcorr u_pcorr e0_pcorr z_pcorr pl_pcorr) (+1 best12.);
  put 'O ' (pr_pcorr p2_pcorr xpl_pcor xpr_pcor xp2_pcor _scorr_ e_scorr l_scorr u_scorr) (+1 best12.);
  put 'O ' (e0_scorr z_scorr pl_scorr pr_scorr p2_scorr xpl_scor xpr_scor xp2_scor _lamcr_) (+1 best12.);
  put 'O ' (e_lamcr _lamrc_ e_lamrc _lamdas_ e_lamdas _ucr_ e_ucr _urc_ e_urc) (+1 best12.);
  put 'O ' (_u_ e_u) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq; exact fisher / point midp; output out=o16 fisher; run;
%names(o16, P)
data _null_; file print; set o16;
  put 'P ' (xpl_fish xpr_fish xp2_fish xpt_fish xmp_fish) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / agree; exact mcnem / point midp; output out=o17 mcnem; run;
%names(o17, Q)
data _null_; file print; set o17;
  put 'Q ' (_mcnem_ p_mcnem xp_mcnem xpt_mcnem xmp_mcnem) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq; exact pchi lrchi mhchi / point midp; output out=o18 chisq; run;
%names(o18, R)
data _null_; file print; set o18;
  put 'R ' (n _pchi_ df_pchi p_pchi xp_pchi xpt_pchi xmp_pchi _lrchi_ df_lrchi) (+1 best12.);
  put 'R ' (p_lrchi xp_lrchi xpt_lrch xmp_lrchi _mhchi_ df_mhchi p_mhchi xp_mhchi xpt_mhch) (+1 best12.);
  put 'R ' (xmp_mhchi xpt_fish xmp_fish _phi_ _contgy_ _cramv_) (+1 best12.);
run;

proc freq data=one noprint; weight n; tables x / chisq(lrchi); exact pchi lrchi / point midp; output out=o19 chisq; run;
%names(o19, S)
data _null_; file print; set o19;
  put 'S ' (n _pchi_ df_pchi p_pchi xp_pchi xpt_pchi xmp_pchi _lrchi_ df_lrchi) (+1 best12.);
  put 'S ' (p_lrchi xp_lrchi xpt_lrch xmp_lrchi) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / measures agree; exact kentb scorr kappa wtkappa symmetry / point midp; output out=o20 kentb scorr agree; run;
%names(o20, T)
data _null_; file print; set o20;
  put 'T ' (n _kentb_ e_kentb l_kentb u_kentb e0_kentb z_kentb pl_kentb pr_kentb) (+1 best12.);
  put 'T ' (p2_kentb xpl_kentb xpr_kentb xp2_kentb xpt_kentb xmp_kentb _scorr_ e_scorr l_scorr) (+1 best12.);
  put 'T ' (u_scorr e0_scorr z_scorr pl_scorr pr_scorr p2_scorr xpl_scor xpr_scor xp2_scor) (+1 best12.);
  put 'T ' (xpt_scor xmp_scorr _tsymm_ df_tsymm p_tsymm xp_tsymm xpt_tsymm xmp_tsymm _kappa_) (+1 best12.);
  put 'T ' (e_kappa l_kappa u_kappa e0_kappa z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp) (+1 best12.);
  put 'T ' (xpr_kapp xp2_kapp xpt_kapp xmp_kappa _wtkap_ e_wtkap l_wtkap u_wtkap e0_wtkap) (+1 best12.);
  put 'T ' (z_wtkap pl_wtkap pr_wtkap p2_wtkap xpl_wtka xpr_wtka xp2_wtka xpt_wtka xmp_wtkap) (+1 best12.);
run;

proc freq data=t23 noprint; weight n; tables r*d / trend jt; exact trend jt / point midp; output out=o21 trend jt; run;
%names(o21, U)
data _null_; file print; set o21;
  put 'U ' (_trend_ df_trend pl_trend pr_trend p2_trend xpl_tren xpr_tren xp2_tren xpt_tren) (+1 best12.);
  put 'U ' (xmp_trend _jt_ z_jt pl_jt pr_jt p2_jt xpl_jt xpr_jt xp2_jt) (+1 best12.);
  put 'U ' (xpt_jt xmp_jt) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r / binomial; exact binomial / point midp; output out=o22 binomial; run;
%names(o22, V)
data _null_; file print; set o22;
  put 'V ' (n _bin_ e_bin l_bin u_bin xl_bin xu_bin e0_bin z_bin) (+1 best12.);
  put 'V ' (pl_bin pr_bin p2_bin xpl_bin xpr_bin xpt_bin xmp_bin xp2_bin) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq(warn=output); exact pchi; output out=o23 pchi; run;
%names(o23, W)
data _null_; file print; set o23;
  put 'W ' (_pchi_ df_pchi p_pchi warn_pchi xp_pchi) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq measures; exact fisher kentb / mc seed=3 n=500; output out=o24 fisher kentb; run;
%names(o24, X)
data _null_; file print; set o24;
  put 'X ' (xp2_fish _kentb_ e_kentb) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / agree trend; exact kappa trend mcnem; output out=o25 agree trend; run;
%names(o25, Y)
data _null_; file print; set o25;
  put 'Y ' (s n _trend_ df_trend pl_trend pr_trend p2_trend xpl_tren xpr_tren) (+1 best12.);
  put 'Y ' (xp2_tren _mcnem_ p_mcnem xp_mcnem _kappa_ e_kappa l_kappa u_kappa e0_kappa) (+1 best12.);
  put 'Y ' (z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp xpr_kapp xp2_kapp _eqkap_ df_eqkap) (+1 best12.);
  put 'Y ' (p_eqkap _cochq_ df_cochq p_cochq) (+1 best12.);
run;

proc freq data=st3 noprint; weight n; tables s*a*b / agree measures; exact kappa wtkappa pcorr; output out=o26 kappa wtkap pcorr; run;
%names(o26, Z)
data _null_; file print; set o26;
  put 'Z ' (s _pcorr_ e_pcorr l_pcorr u_pcorr e0_pcorr z_pcorr pl_pcorr pr_pcorr) (+1 best12.);
  put 'Z ' (p2_pcorr xpl_pcor xpr_pcor xp2_pcor _kappa_ e_kappa l_kappa u_kappa e0_kappa) (+1 best12.);
  put 'Z ' (z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp xpr_kapp xp2_kapp _wtkap_ e_wtkap) (+1 best12.);
  put 'Z ' (l_wtkap u_wtkap e0_wtkap z_wtkap pl_wtkap pr_wtkap p2_wtkap xpl_wtka xpr_wtka) (+1 best12.);
  put 'Z ' (xp2_wtka) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq measures agree relrisk riskdiff trend; exact chisq measures agree or trend; output out=o27 all riskdiff agree trend; run;
%names(o27, AA)
data _null_; file print; set o27;
  put 'AA ' (n _pchi_ df_pchi p_pchi xp_pchi _lrchi_ df_lrchi p_lrchi xp_lrchi) (+1 best12.);
  put 'AA ' (_ajchi_ df_ajchi p_ajchi _mhchi_ df_mhchi p_mhchi xp_mhchi xpl_fish xpr_fish) (+1 best12.);
  put 'AA ' (xp2_fish _phi_ _contgy_ _cramv_ _gamma_ e_gamma _kentb_ e_kentb _stutc_) (+1 best12.);
  put 'AA ' (e_stutc _smdcr_ e_smdcr _smdrc_ e_smdrc _pcorr_ e_pcorr l_pcorr u_pcorr) (+1 best12.);
  put 'AA ' (e0_pcorr z_pcorr pl_pcorr pr_pcorr p2_pcorr xpl_pcor xpr_pcor xp2_pcor _scorr_) (+1 best12.);
  put 'AA ' (e_scorr l_scorr u_scorr e0_scorr z_scorr pl_scorr pr_scorr p2_scorr xpl_scor) (+1 best12.);
  put 'AA ' (xpr_scor xp2_scor _lamcr_ e_lamcr _lamrc_ e_lamrc _lamdas_ e_lamdas _ucr_) (+1 best12.);
  put 'AA ' (e_ucr _urc_ e_urc _u_ e_u _rsk11_ e_rsk11 l_rsk11 u_rsk11) (+1 best12.);
  put 'AA ' (xl_rsk11 xu_rsk11 _rsk21_ e_rsk21 l_rsk21 u_rsk21 xl_rsk21 xu_rsk21 _rsk1_) (+1 best12.);
  put 'AA ' (e_rsk1 l_rsk1 u_rsk1 xl_rsk1 xu_rsk1 _rdif1_ e_rdif1 l_rdif1 u_rdif1) (+1 best12.);
  put 'AA ' (_rsk12_ e_rsk12 l_rsk12 u_rsk12 xl_rsk12 xu_rsk12 _rsk22_ e_rsk22 l_rsk22) (+1 best12.);
  put 'AA ' (u_rsk22 xl_rsk22 xu_rsk22 _rsk2_ e_rsk2 l_rsk2 u_rsk2 xl_rsk2 xu_rsk2) (+1 best12.);
  put 'AA ' (_rdif2_ e_rdif2 l_rdif2 u_rdif2 _rror_ l_rror u_rror) (+1 best12.) (xl_rror xu_rror) (+1 10.6);
  put 'AA ' (_rrc1_ l_rrc1 u_rrc1 _rrc2_ l_rrc2 u_rrc2 _trend_ df_trend pl_trend) (+1 best12.);
  put 'AA ' (pr_trend p2_trend xpl_tren xpr_tren xp2_tren _mcnem_ p_mcnem xp_mcnem _kappa_) (+1 best12.);
  put 'AA ' (e_kappa l_kappa u_kappa e0_kappa z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp) (+1 best12.);
  put 'AA ' (xpr_kapp xp2_kapp) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or; exact or; output out=o28 or; run;
%names(o28, AB)
data _null_; file print; set o28;
  put 'AB ' (_rror_ l_rror u_rror) (+1 best12.) (xl_rror xu_rror) (+1 10.6);
run;

proc freq data=t33 noprint; weight n; tables a*b / jt; exact jt; output out=o29 jt; run;
%names(o29, AC)
data _null_; file print; set o29;
  put 'AC ' (_jt_ z_jt pl_jt pr_jt p2_jt xpl_jt xpr_jt xp2_jt) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / agree; exact mcnem kappa / point; output out=o30 agree; run;
%names(o30, AD)
data _null_; file print; set o30;
  put 'AD ' (n _mcnem_ p_mcnem xp_mcnem xpt_mcnem _kappa_ e_kappa l_kappa u_kappa) (+1 best12.);
  put 'AD ' (e0_kappa z_kappa pl_kappa pr_kappa p2_kappa xpl_kapp xpr_kapp xp2_kapp xpt_kapp) (+1 best12.);
run;

proc freq data=one noprint; weight n; tables x / chisq; output out=o31 pchi; run;
%names(o31, AE)
data _null_; file print; set o31;
  put 'AE ' (n _pchi_ df_pchi p_pchi) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or; output out=o32 relrisk; run;
%names(o32, AF)
data _null_; file print; set o32;
  put 'AF ' (_rror_ l_rror u_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or; exact or; output out=o33 relrisk; run;
%names(o33, AG)
data _null_; file print; set o33;
  put 'AG ' (_rror_ l_rror u_rror) (+1 best12.) (xl_rror xu_rror) (+1 10.6);
run;

proc freq data=t33 noprint; weight n; tables a*b / measures; exact stutc smdcr smdrc pcorr / point midp; output out=o34 stutc smdcr smdrc pcorr; run;
%names(o34, AH)
data _null_; file print; set o34;
  put 'AH ' (_stutc_ e_stutc l_stutc u_stutc e0_stutc z_stutc pl_stutc pr_stutc p2_stutc) (+1 best12.);
  put 'AH ' (xpl_stutc xpr_stutc xp2_stutc xpt_stutc xmp_stutc _smdcr_ e_smdcr l_smdcr u_smdcr) (+1 best12.);
  put 'AH ' (e0_smdcr z_smdcr pl_smdcr pr_smdcr p2_smdcr xpl_smdcr xpr_smdcr xp2_smdcr xpt_smdcr) (+1 best12.);
  put 'AH ' (xmp_smdcr _smdrc_ e_smdrc l_smdrc u_smdrc e0_smdrc z_smdrc pl_smdrc pr_smdrc) (+1 best12.);
  put 'AH ' (p2_smdrc xpl_smdrc xpr_smdrc xp2_smdrc xpt_smdrc xmp_smdrc _pcorr_ e_pcorr l_pcorr) (+1 best12.);
  put 'AH ' (u_pcorr e0_pcorr z_pcorr pl_pcorr pr_pcorr p2_pcorr xpl_pcor xpr_pcor xp2_pcor) (+1 best12.);
  put 'AH ' (xpt_pcor xmp_pcorr) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq agree; exact mcnem / midp; output out=o35 agree; run;
%names(o35, AI)
data _null_; file print; set o35;
  put 'AI ' (n _mcnem_ p_mcnem xp_mcnem xmp_mcnem _kappa_ e_kappa l_kappa u_kappa) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / chisq; exact fisher / point; output out=o36 chisq; run;
%names(o36, AJ)
data _null_; file print; set o36;
  put 'AJ ' (n _pchi_ df_pchi p_pchi _lrchi_ df_lrchi p_lrchi _mhchi_ df_mhchi) (+1 best12.);
  put 'AJ ' (p_mhchi xp2_fish xpt_fish _phi_ _contgy_ _cramv_) (+1 best12.);
run;
