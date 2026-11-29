/* STAT-CONTENTS-001 loud gap: under OPTIONS CENTER (the SAS default) SAS 9.4M9
 * centres the titles, the procedure title and the Position table on LINESIZE;
 * only the NOCENTER layout is verified, so the step fails loud.
 * expect-rc: 2 */
options center linesize=160 pagesize=max;
data d; a=1; run;
proc contents varnum data=d;
ods select position;
run;
