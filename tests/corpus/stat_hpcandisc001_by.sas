/* expect-rc: 1
   STAT-HPCANDISC-001: the chapter 57 fish example (SASHELP.FISH, published
   SAS sample data) in two identical BY groups with ID, CLASS, VAR, NCAN=, OUT=
   and ODS EXCLUDE. Expected listing: the SAS 9.4 / STAT 15.4 reference
   listing, with the truthful opensas thread count (1) in Performance
   Information. rc 1: the one observation with a missing Weight raises the
   reference WARNINGs. The PROC TEMPLATE / SGRENDER plot of the original is
   outside this ticket and omitted. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Fish Measurement Data';
data _oracle_input; set sashelp.fish; do _oracle_by=1 to 2; output; end; run;
proc sort data=_oracle_input; by _oracle_by; run;
proc hpcandisc data=_oracle_input ncan=3 out=outcan;
by _oracle_by;
ods exclude tstruc bstruc pstruc tcoef pcoef;
id Species;
class Species;
var Weight Length1 Length2 Length3 Height Width;
run;
