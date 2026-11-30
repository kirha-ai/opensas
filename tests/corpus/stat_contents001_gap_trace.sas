/* STAT-CONTENTS-001 loud gap: ODS TRACE ON without a selection lists every
 * PROC CONTENTS table (Attributes, Engine/Host, Variables); only the Position
 * table is built, so the step fails loud.
 * expect-rc: 2 */
options nocenter linesize=160 pagesize=max;
data d; a=1; run;
ods trace on;
proc contents varnum data=d;
run;
