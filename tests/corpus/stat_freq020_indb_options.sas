/* STAT-FREQ-020: S154 ch.47 "In-Database Computation" (PDF pp. 3162-3163).
 * SQLGENERATION= is accepted in the OPTIONS statement (every value form a
 * SAS 9.4M9 run accepted) and on a BASE LIBNAME. opensas has no DBMS engine,
 * so all tables here are SAS data sets, where the option has no effect and
 * the results equal a run without it. The three options the chapter says
 * change in-database behaviour (FIRSTOBS=/OBS=, BY NOTSORTED, ORDER=DATA)
 * keep their ordinary SAS data set meaning. Invented data; listing tokens
 * checked against a SAS 9.4M9 run of this program (2026-11-28).
 */
options sqlgeneration=none;
options sqlgeneration=dbms;
options sqlgeneration=(none dbms='TERADATA');
options sqlgeneration=(dbms excludedb='ORACLE' excludeproc="teradata='freq'");
options sqlgeneration='';
libname bx base "." sqlgeneration=dbms;
data a;
input g $ x $ y $ @@;
datalines;
b p u b q v a p v a q v b r u
;
proc freq data=a(firstobs=2 obs=4);
tables x*y / norow nocol nopercent;
run;
proc freq data=a;
by g notsorted;
tables x / nocum;
run;
proc freq data=a order=data;
tables x;
run;
