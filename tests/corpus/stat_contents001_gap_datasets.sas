/* STAT-CONTENTS-001 loud gap: the PROC DATASETS CONTENTS statement creates the
 * same Position table (SAS 9.4M9 lists it under "The DATASETS Procedure"), but
 * its ODS routing is not built; a selection must not drop it silently.
 * expect-rc: 2 */
options nocenter linesize=160 pagesize=max;
data d; a=1; run;
proc datasets lib=work nolist;
ods select position;
contents data=d varnum;
quit;
