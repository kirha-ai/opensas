/* STAT-POWER-005: one-sided ONESAMPLEMEANS t tests (SIDES=1, U, L), forward
   power and inverse NTOTAL: the noncentral t(N-1, sqrt(N)(mean-nullmean)/sd)
   (S154 physical p.7887). SIDES=1 takes the direction of the effect; U for a
   negative effect gives <.001. Every listing below is the SAS 9.4 listing of
   the same statements (batched runs of 2026-11-29, titles removed); H4 and H8
   were predicted by opensas before the SAS run. */
options nodate nonumber nocenter linesize=160 pagesize=max;
/* C23 */
proc power; onesamplemeans mean=8 stddev=40 ntotal=150 sides=u power=.; run;
/* C24 */
proc power; onesamplemeans mean=8 stddev=40 ntotal=150 sides=l power=.; run;
/* C25 */
proc power; onesamplemeans mean=-8 stddev=40 ntotal=150 sides=1 power=.; run;
/* C26 */
proc power; onesamplemeans mean=8 stddev=40 ntotal=. sides=1 power=.8; run;
/* C27 */
proc power; onesamplemeans mean=8 nullmean=10 stddev=4 ntotal=20 sides=l power=.; run;
/* H4 */
proc power; onesamplemeans mean=12 nullmean=10 stddev=5 ntotal=. sides=u power=.9 alpha=.025; run;
/* H8 */
proc power; onesamplemeans mean=-3 stddev=10 ntotal=. sides=1 power=.7; run;
