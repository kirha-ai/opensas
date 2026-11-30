/* STAT-ACECLUS-001: BY groups. Two identical copies of SASHELP.IRIS (public
 * data) form two BY groups; each group must reproduce the SAS 9.4 reference
 * listing (tests/STAT15.4-oracle/STAT-ACECLUS-001, statement_by). The first
 * BY statement (Species, not the sort order) must be ignored: "only the last
 * one specified is used" (p.1033). P=2 is the percentage form of P=.02.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Fisher (1936) Iris Data';
data _oracle_input; set sashelp.iris; do _oracle_by=1 to 2; output; end; run;
proc sort data=_oracle_input; by _oracle_by; run;
proc aceclus data=_oracle_input out=ace p=2 outstat=score;
by Species;
by _oracle_by;
var SepalLength SepalWidth PetalLength PetalWidth ;
run;
