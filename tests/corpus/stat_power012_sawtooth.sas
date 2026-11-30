/* STAT-POWER-012: the exact one-sided binomial test of S154 Example 96.2
   (sawtooth power), null proportion 0.3, proportion 0.2, alpha 0.05, at every
   N from 110 to 140 as an NTOTAL= list. The reference program obtains these
   values through PLOT + ODS OUTPUT PLOTCONTENT (STAT-POWER-017); here the
   Lower Crit Val, Actual Alpha and Power of each row are the SAS 9.4
   reference PlotData listing (NTotal LowerCritVal Alpha Power), and the
   table layout (Index, N Total, Lower/Upper Crit Val, Actual Alpha, Power)
   is the SAS 9.4 listing of an exact NTOTAL list (2026-11-29 batched run).
   The listing drops a trailing zero of Actual Alpha (SAS 9.4 prints 0.049
   at N 115 where PlotData prints 0.0490; same-day run). */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc power;
onesamplefreq test=exact sides = 1 alpha = 0.05 nullproportion = 0.3 proportion = 0.2 ntotal = 110 to 140 power = .;
run;
