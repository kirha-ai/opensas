/* STAT-CONTENTS-001 loud gap: ODS EXCLUDE POSITION leaves the Attributes and
 * Engine/Host tables selected (SAS 9.4M9 lists them); their SAS layout is not
 * built, so the step fails loud instead of printing a partial listing.
 * expect-rc: 2 */
options nocenter linesize=160 pagesize=max;
data d; a=1; run;
ods exclude position;
proc contents varnum data=d;
run;
