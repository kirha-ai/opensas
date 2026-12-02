/* PROC FREQ OUTPUT statement with OR(CL=), RELRISK(CL=) and RISKDIFF(NORISKS)
   (Base SAS Procedures Guide: Statistical Procedures, FREQ, OUTPUT Statement
   pp. 90-101 and "Contents of the OUTPUT Statement Output Data Set"
   pp. 236-237):
   - OR(CL=) writes one limit pair per type under its own name, in a fixed
     order whatever the order of the list: Wald (L_/U_), modified Wald with
     its estimate (M_, WML_/WMU_), exact (XL_/XU_, EXACT OR statement),
     mid-p (MPL_/MPU_), score (SL_/SU_), likelihood ratio (LRL_/LRU_). The
     Wald pair is written with WALD, or when the list has neither EXACT nor
     (without an EXACT OR statement) SCORE;
   - RELRISK(CL=) writes the analysed column only, with the Wald pair only
     under WALD; MEASURES or PRINTALL bring back the default odds ratio and
     both relative risks; RELRISK with tests alone, a variable of the other
     column, or a table that is not 2x2 leaves no statistic and no data set;
   - ALL and MEASURES include the odds ratio and relative risks only under
     the MEASURES option; ALL for a one-way table is CHISQ;
   - RISKDIFFn with RISKDIFF(NORISKS) is the difference of column n.
   Every line of the expected output is real SAS 9.4 M9 output. Exact, mid-p,
   score and likelihood ratio limits are rounded to six decimals (SAS stops
   their iterations near 1e-8). Invented counts. */
options nodate nonumber linesize=200 pagesize=max;
title;
data t22; input r c n @@; datalines;
1 1 12 1 2 5 2 1 7 2 2 16
;
data t23; input r d n @@; datalines;
1 1 9 1 2 7 1 3 3 2 1 4 2 2 8 2 3 12
;
data st; input s r c n @@; datalines;
1 1 1 12 1 1 2 5 1 2 1 7 1 2 2 16 2 1 1 9 2 1 2 8 2 2 1 4 2 2 2 13
;
data t33; input a b n @@; datalines;
1 1 10 1 2 4 1 3 2 2 1 3 2 2 9 2 3 5 3 1 1 3 2 6 3 3 11
;
data one; input x n @@; datalines;
1 14 2 9 3 7
;
data t22z; input r c n @@; datalines;
1 1 0 1 2 5 2 1 7 2 2 16
;
data byd; set st; run;
data mix; input g r c n @@; datalines;
1 1 1 3 1 1 2 4 1 2 1 5 1 2 2 6 1 3 1 9 1 3 2 7 2 1 1 2 2 2 1 1 2 1 2 3 2 2 2 5
;
%macro names(ds, tag);
%if %sysfunc(exist(&ds)) %then %do;
proc contents data=&ds out=_c(keep=varnum name label) noprint; run;
proc sort data=_c; by varnum; run;
data _null_; file print; set _c; put "&tag " name +(-1) '=' label; run;
%end;
%else %do;
data _null_; file print; put "&tag no data set"; run;
%end;
%mend;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=(wald score lr midp exact)); output out=o1 or; run;
%names(o1, A)
data _null_; file print; set o1;
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  lrl_rror=round(lrl_rror,1e-6);
  lru_rror=round(lru_rror,1e-6);
  put 'A ' (_rror_ l_rror u_rror mpl_rror mpu_rror sl_rror su_rror lrl_rror lru_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=(exact midp)); output out=o2 relrisk; run;
%names(o2, B)
data _null_; file print; set o2;
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  put 'B ' (_rror_ mpl_rror mpu_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=waldmodified); output out=o3 or; run;
%names(o3, C)
data _null_; file print; set o3;
  put 'C ' (_rror_ l_rror u_rror m_rror wml_rror wmu_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=score) alpha=.1; output out=o4 or; run;
%names(o4, D)
data _null_; file print; set o4;
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  put 'D ' (_rror_ sl_rror su_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score); output out=o5 relrisk; run;
%names(o5, E)
data _null_; file print; set o5;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'E ' (_rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=waldmodified); output out=o6 relrisk; run;
%names(o6, F)
data _null_; file print; set o6;
  put 'F ' (_rrc1_ m_rrc1 wml_rrc1 wmu_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=lr column=2); output out=o7 relrisk; run;
%names(o7, G)
data _null_; file print; set o7;
  lrl_rrc2=round(lrl_rrc2,1e-6);
  lru_rrc2=round(lru_rrc2,1e-6);
  put 'G ' (_rrc2_ lrl_rrc2 lru_rrc2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score); output out=o8 rrc2; run;
%names(o8, H)

proc freq data=t22 noprint; weight n; tables r*c / relrisk(equal); output out=o9 relrisk; run;
%names(o9, I)

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score printall); output out=o10 relrisk; run;
%names(o10, J)
data _null_; file print; set o10;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'J ' (_rror_ l_rror u_rror _rrc1_ l_rrc1 u_rrc1 sl_rrc1 su_rrc1 _rrc2_) (+1 best12.);
  put 'J ' (l_rrc2 u_rrc2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score) or; output out=o11 relrisk; run;
%names(o11, K)
data _null_; file print; set o11;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'K ' (_rror_ l_rror u_rror _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score) or(cl=score); output out=o12 relrisk; run;
%names(o12, L)
data _null_; file print; set o12;
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'L ' (_rror_ sl_rror su_rror _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / relrisk(cl=score); output out=o13 relrisk; run;
%names(o13, M)
data _null_; file print; set o13;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'M ' (s _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=byd noprint; by s; weight n; tables r*c / relrisk(cl=(wald lr)); output out=o14 relrisk; run;
%names(o14, N)
data _null_; file print; set o14;
  lrl_rrc1=round(lrl_rrc1,1e-6);
  lru_rrc1=round(lru_rrc1,1e-6);
  put 'N ' (s _rrc1_ l_rrc1 u_rrc1 lrl_rrc1 lru_rrc1) (+1 best12.);
run;

proc freq data=t23 noprint; weight n; tables r*d / relrisk(cl=score); output out=o15 relrisk; run;
%names(o15, O)

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=waldmodified column=2) measures; output out=o16 measures; run;
%names(o16, P)
data _null_; file print; set o16;
  put 'P ' (n _gamma_ e_gamma _kentb_ e_kentb _stutc_ e_stutc _smdcr_ e_smdcr) (+1 best12.);
  put 'P ' (_smdrc_ e_smdrc _pcorr_ e_pcorr _scorr_ e_scorr _lamcr_ e_lamcr _lamrc_) (+1 best12.);
  put 'P ' (e_lamrc _lamdas_ e_lamdas _ucr_ e_ucr _urc_ e_urc _u_ e_u) (+1 best12.);
  put 'P ' (_rror_ l_rror u_rror _rrc1_ l_rrc1 u_rrc1 _rrc2_ l_rrc2 u_rrc2) (+1 best12.);
  put 'P ' (m_rrc2 wml_rrc2 wmu_rrc2) (+1 best12.);
run;

proc freq data=t22z noprint; weight n; tables r*c / relrisk(cl=(wald score lr waldmodified)); output out=o17 relrisk; run;
%names(o17, Q)
data _null_; file print; set o17;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  lrl_rrc1=round(lrl_rrc1,1e-6);
  lru_rrc1=round(lru_rrc1,1e-6);
  put 'Q ' (_rrc1_ l_rrc1 u_rrc1 m_rrc1 wml_rrc1 wmu_rrc1 sl_rrc1 su_rrc1 lrl_rrc1) (+1 best12.);
  put 'Q ' (lru_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score noninf); output out=o18 relrisk; run;
%names(o18, R)
data _null_; file print; set o18;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'R ' (_rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk(cl=score column=2) measures; output out=o19 relrisk; run;
%names(o19, S)
data _null_; file print; set o19;
  sl_rrc2=round(sl_rrc2,1e-6);
  su_rrc2=round(su_rrc2,1e-6);
  put 'S ' (_rror_ l_rror u_rror _rrc1_ l_rrc1 u_rrc1 _rrc2_ l_rrc2 u_rrc2) (+1 best12.);
  put 'S ' (sl_rrc2 su_rrc2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=midp) relrisk(cl=score); output out=o20 relrisk; run;
%names(o20, T)
data _null_; file print; set o20;
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'T ' (_rror_ l_rror u_rror mpl_rror mpu_rror _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=score); exact or; output out=o21 or; run;
%names(o21, U)
data _null_; file print; set o21;
  xl_rror=round(xl_rror,1e-6);
  xu_rror=round(xu_rror,1e-6);
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  put 'U ' (_rror_ l_rror u_rror xl_rror xu_rror sl_rror su_rror) (+1 best12.);
run;

proc freq data=t22z noprint; weight n; tables r*c / or(cl=(wald score lr midp waldmodified exact)); output out=o22 or; run;
%names(o22, V)
data _null_; file print; set o22;
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  lrl_rror=round(lrl_rror,1e-6);
  lru_rror=round(lru_rror,1e-6);
  put 'V ' (_rror_ l_rror u_rror m_rror wml_rror wmu_rror mpl_rror mpu_rror sl_rror) (+1 best12.);
  put 'V ' (su_rror lrl_rror lru_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=(exact midp)) relrisk(cl=score); output out=o23 relrisk; run;
%names(o23, W)
data _null_; file print; set o23;
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'W ' (_rror_ mpl_rror mpu_rror _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=waldmodified); exact or; output out=o24 or; run;
%names(o24, X)
data _null_; file print; set o24;
  xl_rror=round(xl_rror,1e-6);
  xu_rror=round(xu_rror,1e-6);
  put 'X ' (_rror_ l_rror u_rror m_rror wml_rror wmu_rror xl_rror xu_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=(waldmodified midp score lr wald)); exact or; output out=o25 or; run;
%names(o25, Y)
data _null_; file print; set o25;
  xl_rror=round(xl_rror,1e-6);
  xu_rror=round(xu_rror,1e-6);
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  lrl_rror=round(lrl_rror,1e-6);
  lru_rror=round(lru_rror,1e-6);
  put 'Y ' (_rror_ l_rror u_rror m_rror wml_rror wmu_rror xl_rror xu_rror mpl_rror) (+1 best12.);
  put 'Y ' (mpu_rror sl_rror su_rror lrl_rror lru_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=score) measures; output out=o26 relrisk; run;
%names(o26, Z)
data _null_; file print; set o26;
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  put 'Z ' (_rror_ l_rror u_rror sl_rror su_rror _rrc1_ l_rrc1 u_rrc1 _rrc2_) (+1 best12.);
  put 'Z ' (l_rrc2 u_rrc2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=waldmodified) relrisk(cl=score); output out=o27 relrisk; run;
%names(o27, AA)
data _null_; file print; set o27;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'AA ' (_rror_ l_rror u_rror m_rror wml_rror wmu_rror _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=mix noprint; by g; weight n; tables r*c / or(cl=(score wald)); output out=o28 or n; run;
%names(o28, AB)
data _null_; file print; set o28;
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  put 'AB ' (g n _rror_ l_rror u_rror sl_rror su_rror) (+1 best12.);
run;

proc freq data=mix noprint; by g; weight n; tables r*c / relrisk(cl=score) chisq; output out=o29 relrisk chisq; run;
%names(o29, AC)
data _null_; file print; set o29;
  sl_rrc1=round(sl_rrc1,1e-6);
  su_rrc1=round(su_rrc1,1e-6);
  put 'AC ' (g n _pchi_ df_pchi p_pchi _lrchi_ df_lrchi p_lrchi _ajchi_) (+1 best12.);
  put 'AC ' (df_ajchi p_ajchi _mhchi_ df_mhchi p_mhchi xpl_fish xpr_fish xp2_fish _phi_) (+1 best12.);
  put 'AC ' (_contgy_ _cramv_ _rrc1_ sl_rrc1 su_rrc1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=(score lr)); output out=o30 or; run;
%names(o30, AD)
data _null_; file print; set o30;
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  lrl_rror=round(lrl_rror,1e-6);
  lru_rror=round(lru_rror,1e-6);
  put 'AD ' (_rror_ sl_rror su_rror lrl_rror lru_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / or(cl=(score lr midp)); output out=o31 or; run;
%names(o31, AE)
data _null_; file print; set o31;
  mpl_rror=round(mpl_rror,1e-6);
  mpu_rror=round(mpu_rror,1e-6);
  sl_rror=round(sl_rror,1e-6);
  su_rror=round(su_rror,1e-6);
  lrl_rror=round(lrl_rror,1e-6);
  lru_rror=round(lru_rror,1e-6);
  put 'AE ' (_rror_ mpl_rror mpu_rror sl_rror su_rror lrl_rror lru_rror) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / chisq relrisk; output out=o32 all; run;
%names(o32, AF)
data _null_; file print; set o32;
  put 'AF ' (n _pchi_ df_pchi p_pchi _lrchi_ df_lrchi p_lrchi _ajchi_ df_ajchi) (+1 best12.);
  put 'AF ' (p_ajchi _mhchi_ df_mhchi p_mhchi xpl_fish xpr_fish xp2_fish _phi_ _contgy_) (+1 best12.);
  put 'AF ' (_cramv_) (+1 best12.);
run;

proc freq data=one noprint; weight n; tables x / chisq; output out=o33 all; run;
%names(o33, AG)
data _null_; file print; set o33;
  put 'AG ' (n _pchi_ df_pchi p_pchi) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk; output out=o34 all; run;
%names(o34, AH)

proc freq data=one noprint; weight n; tables x / chisq(lrchi); output out=o35 all; run;
%names(o35, AI)
data _null_; file print; set o35;
  put 'AI ' (n _pchi_ df_pchi p_pchi _lrchi_ df_lrchi p_lrchi) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / relrisk; output out=o36 measures; run;
%names(o36, AJ)

proc freq data=t22 noprint; weight n; tables r*c / relrisk(equal); output out=o37 all n; run;
%names(o37, AK)
data _null_; file print; set o37;
  put 'AK ' (n) (+1 best12.);
run;

proc freq data=t33 noprint; weight n; tables a*b / relrisk(cl=score); output out=o38 relrisk n; run;
%names(o38, AL)
data _null_; file print; set o38;
  put 'AL ' (n) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks); output out=o39 riskdiff1; run;
%names(o39, AM)
data _null_; file print; set o39;
  put 'AM ' (n _rdif1_ e_rdif1 l_rdif1 u_rdif1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks); output out=o40 riskdiff2; run;
%names(o40, AN)
data _null_; file print; set o40;
  put 'AN ' (n _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks column=both); output out=o41 riskdiff1 riskdiff2; run;
%names(o41, AO)
data _null_; file print; set o41;
  put 'AO ' (n _rdif1_ e_rdif1 l_rdif1 u_rdif1 _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks); output out=o42 riskdiff1 rsk11; run;
%names(o42, AP)
data _null_; file print; set o42;
  xl_rsk11=round(xl_rsk11,1e-6);
  xu_rsk11=round(xu_rsk11,1e-6);
  put 'AP ' (n _rsk11_ e_rsk11 l_rsk11 u_rsk11 xl_rsk11 xu_rsk11 _rdif1_ e_rdif1) (+1 best12.);
  put 'AP ' (l_rdif1 u_rdif1) (+1 best12.);
run;

proc freq data=t22 noprint; weight n; tables r*c / riskdiff(norisks column=both); output out=o43 riskdiff2; run;
%names(o43, AQ)
data _null_; file print; set o43;
  put 'AQ ' (n _rdif2_ e_rdif2 l_rdif2 u_rdif2) (+1 best12.);
run;
