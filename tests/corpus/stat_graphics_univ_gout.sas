/* FEAT-base-stat-graphics: with ODS Graphics off, GOUT= saves each traditional
 * histogram as a GRSEG entry of a SAS catalog (Statistical Procedures pp.302,
 * 423) and the native SVG stands in for the device output. Entry names, the
 * renaming NOTEs, the ODS TRACE records (data name GRSEG) and the
 * DICTIONARY.CATALOGS rows are those of SAS 9.4M9 for these steps: the default
 * name UNIVAR, NAME= upper-cased and made a valid SAS name, and the first free
 * numeric suffix within eight characters for a name already in the catalog.
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input x y g $ @@; datalines;
1 2 a 2 5 a 3 5 a 4 9 a 5 8 b 6 13 b 7 12 b 8 17 b
;
ods graphics off;
ods trace on;
proc univariate data=d noprint gout=mycat;
  var x;
  histogram x / name='hh';
  histogram x;
  histogram x / name='hh' description='my desc';
run;
proc univariate data=d noprint gout=work.mycat2; by g; var x; histogram x / des='d1'; run;
proc univariate data=d noprint gout=work.mycat4;
  var x;
  histogram x / noplot;
  histogram x / name='a b';
  histogram x / name='1abc';
  histogram x / name='abcdefgh';
  histogram x / name='abcdefgh';
run;
ods trace off;
/* Without GOUT=, ODS GRAPHICS OFF still draws nothing. */
proc univariate data=d noprint; var x; histogram x; run;
proc sql;
  select libname, memname, memtype, objname, objtype, objdesc from dictionary.catalogs
  where libname='WORK' order by memname, objname;
  select count(*) as entries from sashelp.vcatalg;
quit;
