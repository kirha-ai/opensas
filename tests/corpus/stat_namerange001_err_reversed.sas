/* expect-rc: 1
 * STAT-NAMERANGE-001: an OF name range list resolves at its statement; this
 * shape is a compile ERROR that stops the step (SAS 9.4 wording; SAS also adds
 * the function's "does not have enough arguments" ERROR 71-185, not
 * reproduced). Nothing is printed. Invented data.
 */
data _null_; file print; a=1; b=2; c=3; s=sum(of c--a); put 'E ' s=; run;
