/* BUG-pathnamefileref: INFILE LINESIZE= must lie in 10..32767 — SAS 9.4
   stops the step with "ERROR 7-322: 10 <= LS <= 32767." expect-rc: 1 */
data a;
  infile datalines linesize=9;
  input x $;
datalines;
abc
;
run;
