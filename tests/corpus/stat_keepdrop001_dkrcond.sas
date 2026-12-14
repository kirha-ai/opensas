/* expect-rc: 1
 * STAT-KEEPDROP-001: DKROCOND=/DKRICOND= over KEEP/DROP/RENAME overlap, from
 * SAS 9.4 runs. NOWARN silences the overlap messages and keeps the
 * same column sets; at the DKRICOND=ERROR default an input rename= of a
 * variable keep= removed is "ERROR: Variable a is not on file WORK.SRC." plus
 * "ERROR: Invalid DROP, KEEP, or RENAME option on file WORK.SRC." and the step
 * stops (opensas names the set as stored). Invented data.
 */
data src; x=1; a=2; y=3; run;
options dkrocond=nowarn;
data d01; x=1; a=2; y=3; keep x a y; drop a; run;
data d02(keep=x a drop=a); x=1; a=2; y=3; run;
data q26; x=1; a=2; y=3; drop a; rename a=b; run;
data q27(keep=x a); x=1; a=2; y=3; drop a; run;
options dkricond=nowarn;
data q23; set src(keep=x y rename=(a=b)); run;
options dkricond=error dkrocond=warn;
data _null_; file print; set d01; put "d01 " x= a= b= y=; run;
data _null_; file print; set d02; put "d02 " x= a= b= y=; run;
data _null_; file print; set q26; put "q26 " x= a= b= y=; run;
data _null_; file print; set q27; put "q27 " x= a= b= y=; run;
data _null_; file print; set q23; put "q23 " x= a= b= y=; run;
data c30; set src(keep=x y rename=(a=b)); run;
