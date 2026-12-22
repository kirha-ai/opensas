/* BUG-datefnshift: FILE LINESIZE= must lie in 10..32767 — SAS 9.4 M9 stops
   the step with "ERROR 7-322: 10 <= LS <= 32767." for 0, 1, 5, 9 and 40000,
   on the log, FILE PRINT and an external file alike. expect-rc: 1 */
data _null_;
  file log ls=9;
  put 'xyz';
run;
