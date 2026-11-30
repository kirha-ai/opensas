/* STAT-POWER-005: PROC POWER ONEWAYANOVA, one scenario per statement.
   Overall F test (TEST=OVERALL, the default without CONTRAST=) and the single
   DF contrast (two-sided F, one-sided t for SIDES=1/U/L; reversing the
   contrast reverses the direction of the one-sided tests), forward power and
   inverse NTOTAL / NPERGROUP, with GROUPWEIGHTS= (totals are multiples of the
   reduced weight sum: (2 4 6) allocates like (1 2 3)), GROUPNS=,
   NULLCONTRAST=, ALPHA= and NFRACTIONAL (NPERGROUP solution). C1-C4 are the
   documented examples of S154 physical pp.7790-7791. Every listing below is
   the SAS 9.4 listing of the same statements (batched runs of 2026-11-29,
   titles removed); H1-H7 were predicted by opensas before the SAS run.
   Fixed elements list supplied parameters before defaults in the documented
   internal order. */
options nodate nonumber nocenter linesize=160 pagesize=max;
/* C1 */
proc power; onewayanova test=contrast contrast = (1 0 -1) groupmeans = 3 | 7 | 8 stddev = 4 npergroup = 50 power = .; run;
/* C2 */
proc power; onewayanova test=contrast contrast = (1 0 -1) groupmeans = 3 | 7 | 8 stddev = 4 groupweights = (1 2 2) ntotal = . power = 0.9; run;
/* C3 */
proc power; onewayanova test=contrast contrast = (1 0 -1) groupmeans = 3 | 7 | 8 stddev = 4 groupns = (20 40 40) power = .; run;
/* C4 */
proc power; onewayanova test=overall groupmeans = 3 | 7 | 8 stddev = 4 npergroup = 50 power = .; run;
/* C5 */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 npergroup = . power = 0.9; run;
/* C6 */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 ntotal = . power = 0.9; run;
/* C7 */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 groupweights=(1 2 3) ntotal = 60 power = .; run;
/* C8 */
proc power; onewayanova contrast=(1 -1 0) groupmeans = (3 7 8) stddev = 4 npergroup=10 sides=u power = .; run;
/* C9 */
proc power; onewayanova contrast=(1 -1 0) groupmeans = (3 7 8) stddev = 4 npergroup=10 sides=l power = .; run;
/* C10 */
proc power; onewayanova contrast=(1 -1 0) groupmeans = (3 7 8) stddev = 4 npergroup=10 sides=1 power = .; run;
/* C11 */
proc power; onewayanova contrast=(1 -1 0) groupmeans = (3 7 8) stddev = 4 npergroup=10 sides=2 nullcontrast=-1 alpha=0.1 power = .; run;
/* C12 */
proc power; onewayanova contrast=(1 -1 0) groupmeans = (3 7 8) stddev = 4 sides=1 npergroup=. power = .8; run;
/* C13 */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 groupns=(5 6 7) power = .; run;
/* C14 */
proc power; onewayanova groupmeans = (3 7 8) stddev = 4 groupweights=(1 2 3) ntotal = . power = 0.9; run;
/* C15 */
proc power; onewayanova groupmeans = (3 7 8 10) stddev = 4 alpha=0.01 npergroup = 20 power = .; run;
/* C18 */
proc power; onewayanova nfractional groupmeans = (3 7 8) stddev = 4 npergroup = . power = .9; run;
/* C19 */
proc power; onewayanova contrast=(1 0 -1) groupmeans = (3 7 8) stddev = 4 npergroup = 20 power = .; run;
/* C20 */
proc power; onewayanova contrast=(-1 0 1) groupmeans = (3 7 8) stddev = 4 npergroup = 20 sides=u power = .; run;
/* C21 */
proc power; onewayanova contrast=(1 0 -1) groupmeans = (3 7 8) stddev = 4 npergroup = 20 sides=u power = .; run;
/* C22 */
proc power; onewayanova groupmeans = (3 3 3) stddev = 4 npergroup = 20 power = .; run;
/* H1 */
proc power; onewayanova groupmeans=(3 7 8) stddev=4 ntotal=60 power=.; run;
/* H2 */
proc power; onewayanova contrast=(1 -2 1) groupmeans=(1 4 5) stddev=3 groupns=(8 10 12) sides=L nullcontrast=1 power=.; run;
/* H3 */
proc power; onewayanova contrast=(1 0 -1) groupmeans=3|7|8 stddev=4 groupweights=(1 2 2) ntotal=. power=.8 sides=1 alpha=.01; run;
/* H5 */
proc power; onewayanova groupmeans=(10 12 15 11 9) stddev=6 npergroup=. power=.85 alpha=.1; run;
/* H7 */
proc power; onewayanova test=overall groupmeans=(3 7 8) stddev=4 ntotal=. groupweights=(2 4 6) power=.9; run;
