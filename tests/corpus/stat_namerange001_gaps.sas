/* expect-rc: 2
 * STAT-NAMERANGE-001: a name range list in a context opensas does not resolve
 * yet (here PROC PRINT VAR, which used to print only the two endpoints) fails
 * visibly (D-009 gap) and ends the run. Arithmetic `x--y` (x minus minus y)
 * is unaffected. The other unresolved contexts (KEEP=/DROP= options, PUT,
 * ARRAY, RETAIN, FORMAT, LENGTH, PROC BY/CLASS/TABLES) are covered by the
 * parser.zig unit test "STAT-NAMERANGE-001". Invented data.
 */
data one; x=1; a=5; c='k'; y=2; z=9; run;
data _null_; file print; set one; d=x--y; numeric=1; e=x-numeric-y; put 'G00 ' d= e=; run;
proc print data=one; var a--y; run;
