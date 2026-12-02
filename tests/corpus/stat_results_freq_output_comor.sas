/* PROC FREQ OUTPUT statement with the exact tests across strata (Base SAS
   Procedures Guide: Statistical Procedures, FREQ, OUTPUT Statement pp. 90-101,
   EXACT Statement, and "Contents of the OUTPUT Statement Output Data Set"
   pp. 236-237):
   - EXACT COMOR adds the exact limits and the exact test of the common odds
     ratio after the Mantel-Haenszel estimate (XL_/XU_COMOR, XPL_/XPR_COMOR,
     XPT_COMOR, XP2A_/XP2B_/XP2C_COMOR); the one-sided p-value is stored on
     its side and the other side is missing;
   - EXACT EQOR adds Zelen's test (_EQOR_, XP_EQOR) after the Breslow-Day
     test, or alone under the OUTPUT option EQOR;
   - EXACT COMOR or EQOR without the CMH option still has the estimates;
   - strata that are not 2x2 have neither; EQOR without EXACT EQOR is not
     written;
   - N or NMISS asked for by name keep one observation per stratum.
   Every line of the expected output is real SAS 9.4 M9 output. Exact limits
   are rounded to six decimals (SAS stops their iterations near 1e-8).
   Invented counts. */
options nodate nonumber linesize=200 pagesize=max;
title;
data st; input s r c n @@; datalines;
1 1 1 12 1 1 2 5 1 2 1 7 1 2 2 16 2 1 1 9 2 1 2 8 2 2 1 4 2 2 2 13
;
data st3; input s a b n @@; datalines;
1 1 1 10 1 1 2 4 1 1 3 2 1 2 1 3 1 2 2 9 1 2 3 5 1 3 1 1 1 3 2 6 1 3 3 11
2 1 1 8 2 1 2 5 2 1 3 3 2 2 1 4 2 2 2 7 2 2 3 6 2 3 1 2 2 3 2 5 2 3 3 9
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

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact eqor; output out=o1 cmh; run;
%names(o1, A)
data _null_; file print; set o1;
  put 'A ' (s n _cmhcor_ df_cmhco p_cmhcor _cmhrms_ df_cmhrm p_cmhrms _cmhga_) (+1 best12.);
  put 'A ' (df_cmhga p_cmhga _mhor_ l_mhor u_mhor _lgor_ l_lgor u_lgor _mhrrc1_) (+1 best12.);
  put 'A ' (l_mhrrc1 u_mhrrc1 _lgrrc1_ l_lgrrc1 u_lgrrc1 _mhrrc2_ l_mhrrc2 u_mhrrc2 _lgrrc2_) (+1 best12.);
  put 'A ' (l_lgrrc2 u_lgrrc2 _bdchi_ df_bdchi p_bdchi _eqor_ xp_eqor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact comor; output out=o2 cmh; run;
%names(o2, B)
data _null_; file print; set o2;
  xl_comor=round(xl_comor,1e-6);
  xu_comor=round(xu_comor,1e-6);
  put 'B ' (s n _cmhcor_ df_cmhco p_cmhcor _cmhrms_ df_cmhrm p_cmhrms _cmhga_) (+1 best12.);
  put 'B ' (df_cmhga p_cmhga _mhor_ l_mhor u_mhor xl_comor xu_comor xpl_comor xpr_comor) (+1 best12.);
  put 'B ' (xpt_comor xp2a_comor xp2b_comor xp2c_comor _lgor_ l_lgor u_lgor _mhrrc1_ l_mhrrc1) (+1 best12.);
  put 'B ' (u_mhrrc1 _lgrrc1_ l_lgrrc1 u_lgrrc1 _mhrrc2_ l_mhrrc2 u_mhrrc2 _lgrrc2_ l_lgrrc2) (+1 best12.);
  put 'B ' (u_lgrrc2 _bdchi_ df_bdchi p_bdchi) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact eqor comor; output out=o3 eqor; run;
%names(o3, C)
data _null_; file print; set o3;
  put 'C ' (s _eqor_ xp_eqor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact eqor; output out=o4 mhor lgor bdchi; run;
%names(o4, D)
data _null_; file print; set o4;
  put 'D ' (s _mhor_ l_mhor u_mhor _lgor_ l_lgor u_lgor _bdchi_ df_bdchi) (+1 best12.);
  put 'D ' (p_bdchi _eqor_ xp_eqor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c; exact comor eqor; output out=o5 eqor comor; run;
%names(o5, E)
data _null_; file print; set o5;
  xl_comor=round(xl_comor,1e-6);
  xu_comor=round(xu_comor,1e-6);
  put 'E ' (s _mhor_ l_mhor u_mhor xl_comor xu_comor xpl_comor xpr_comor xpt_comor) (+1 best12.);
  put 'E ' (xp2a_comor xp2b_comor xp2c_comor _eqor_ xp_eqor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh1; exact comor; output out=o6 cmh1; run;
%names(o6, F)
data _null_; file print; set o6;
  xl_comor=round(xl_comor,1e-6);
  xu_comor=round(xu_comor,1e-6);
  put 'F ' (s n _cmhcor_ df_cmhco p_cmhcor _mhor_ l_mhor u_mhor xl_comor) (+1 best12.);
  put 'F ' (xu_comor xpl_comor xpr_comor xpt_comor xp2a_comor xp2b_comor xp2c_comor _lgor_ l_lgor) (+1 best12.);
  put 'F ' (u_lgor _mhrrc1_ l_mhrrc1 u_mhrrc1 _lgrrc1_ l_lgrrc1 u_lgrrc1 _mhrrc2_ l_mhrrc2) (+1 best12.);
  put 'F ' (u_mhrrc2 _lgrrc2_ l_lgrrc2 u_lgrrc2 _bdchi_ df_bdchi p_bdchi) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh alpha=.1; exact comor; output out=o7 mhor; run;
%names(o7, G)
data _null_; file print; set o7;
  xl_comor=round(xl_comor,1e-6);
  xu_comor=round(xu_comor,1e-6);
  put 'G ' (s _mhor_ l_mhor u_mhor xl_comor xu_comor xpl_comor xpr_comor xpt_comor) (+1 best12.);
  put 'G ' (xp2a_comor xp2b_comor xp2c_comor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact comor; output out=o8 lgor; run;
%names(o8, H)
data _null_; file print; set o8;
  put 'H ' (s _lgor_ l_lgor u_lgor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact eqor; output out=o9 bdchi; run;
%names(o9, I)
data _null_; file print; set o9;
  put 'I ' (s _bdchi_ df_bdchi p_bdchi _eqor_ xp_eqor) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; output out=o10 cmh eqor; run;
%names(o10, J)
data _null_; file print; set o10;
  put 'J ' (s n _cmhcor_ df_cmhco p_cmhcor _cmhrms_ df_cmhrm p_cmhrms _cmhga_) (+1 best12.);
  put 'J ' (df_cmhga p_cmhga _mhor_ l_mhor u_mhor _lgor_ l_lgor u_lgor _mhrrc1_) (+1 best12.);
  put 'J ' (l_mhrrc1 u_mhrrc1 _lgrrc1_ l_lgrrc1 u_lgrrc1 _mhrrc2_ l_mhrrc2 u_mhrrc2 _lgrrc2_) (+1 best12.);
  put 'J ' (l_lgrrc2 u_lgrrc2 _bdchi_ df_bdchi p_bdchi) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact comor eqor; output out=o11 mhrrc1; run;
%names(o11, K)
data _null_; file print; set o11;
  put 'K ' (s _mhrrc1_ l_mhrrc1 u_mhrrc1) (+1 best12.);
run;

proc freq data=st3 noprint; weight n; tables s*a*b / cmh; exact eqor comor; output out=o12 cmh; run;
%names(o12, L)
data _null_; file print; set o12;
  put 'L ' (s n _cmhcor_ df_cmhco p_cmhcor _cmhrms_ df_cmhrm p_cmhrms _cmhga_) (+1 best12.);
  put 'L ' (df_cmhga p_cmhga) (+1 best12.);
run;

proc freq data=st noprint; weight n; tables s*r*c / cmh; exact comor eqor; output out=o13 cmh n nmiss; run;
%names(o13, M)
data _null_; file print; set o13;
  xl_comor=round(xl_comor,1e-6);
  xu_comor=round(xu_comor,1e-6);
  put 'M ' (s n nmiss _cmhcor_ df_cmhco p_cmhcor _cmhrms_ df_cmhrm p_cmhrms) (+1 best12.);
  put 'M ' (_cmhga_ df_cmhga p_cmhga _mhor_ l_mhor u_mhor xl_comor xu_comor xpl_comor) (+1 best12.);
  put 'M ' (xpr_comor xpt_comor xp2a_comor xp2b_comor xp2c_comor _lgor_ l_lgor u_lgor _mhrrc1_) (+1 best12.);
  put 'M ' (l_mhrrc1 u_mhrrc1 _lgrrc1_ l_lgrrc1 u_lgrrc1 _mhrrc2_ l_mhrrc2 u_mhrrc2 _lgrrc2_) (+1 best12.);
  put 'M ' (l_lgrrc2 u_lgrrc2 _bdchi_ df_bdchi p_bdchi _eqor_ xp_eqor) (+1 best12.);
run;
