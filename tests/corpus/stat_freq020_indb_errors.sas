/* expect-rc: 1. STAT-FREQ-020: S154 ch.47 "In-Database Computation".
 * In-database computation needs a DBMS table behind a SAS/ACCESS LIBNAME
 * engine; opensas has none, so the LIBNAME statement is rejected (rc 1, the
 * class an unlicensed SAS gives, docs/decisions.md engine split) instead of
 * being skipped while PROC FREQ runs on. Invalid SQLGENERATION= values carry
 * the SAS 9.4M9 wording (ERROR 14-12, ERROR 23-7; 2026-11-28 run).
 */
options nosyntaxcheck;
libname td teradata server=dbhost user=u password=p;
options sqlgeneration=bogus;
options sqlgeneration=(dbms foo='x');
libname bx base "." sqlgeneration=bogus;
data a; input x $ @@; datalines;
p q p
;
proc freq data=a; tables x; run;
