/* expect-rc: 2. STAT-FREQ-020 loud gap: an SQLGENERATION= value of a token
 * class never observed on SAS (a number) is not guessed into the inert or
 * the user-error class (D-018); it is a named gap and no listing runs.
 */
options sqlgeneration=5;
data a; input x $ @@; datalines;
p q
;
proc freq data=a; tables x; run;
