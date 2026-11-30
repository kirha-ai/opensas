/* expect-rc: 2
 * STAT-COMMON-013: the shared Bayesian prior/posterior-summary contracts
 * (src/stat/bayes_posterior.zig) are verified in Zig against closed-form
 * conjugate posteriors. Drawing posterior samples that must match SAS needs
 * SAS's random-number stream, so PROC MCMC (STAT-MCMC-001/002) stays a loud
 * D-009 gap: no substitute generator, no plausible-looking summary table.
 * Invented data; normal prior on a normal mean with known variance.
 */
data sample;
 input x @@;
 datalines;
43 90 84 87 116 95 86 99 93 92 121 71
;
run;
proc mcmc data=sample seed=271828 nbi=100 nmc=1000 thin=1 diag=none outpost=posterior;
 parms mu 90; prior mu ~ normal(0, var=10000); model x ~ normal(mu, var=100);
run;
