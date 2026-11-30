/* STAT-SASHELP-005 loud gap: a misspelled leukemia member (SASHELP.LEUKEMIA
 * is not built in; the published leukemia data are LEUTRAIN and LEUTEST)
 * is the ordinary "does not exist" error, never substitute data.
 * expect-rc: 1 */
data _null_;
  set sashelp.leukemia;
run;
