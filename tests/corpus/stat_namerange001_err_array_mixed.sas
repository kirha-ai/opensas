/* expect-rc: 1
 * STAT-NAMERANGE-001: SAS 9.4 ERROR for this name range list shape (log
 * wording from a SAS 9.4 run, dev1 probe p4.sas); nothing is printed.
 * Invented data.
 */
data _null_; file print; x=1; c='k'; y=2; array q{*} x--y; n=dim(q); put n=; run;
