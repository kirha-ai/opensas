/* expect-rc: 1
 * STAT-NAMERANGE-001: SAS 9.4 ERROR for this name range list shape (log
 * wording from a SAS 9.4 run, dev1 probe p4.sas); nothing is printed.
 * Invented data.
 */
data one; x=1; a=5; c='k'; y=2; z=9; run;
proc print data=one noobs; var a--q; run;
