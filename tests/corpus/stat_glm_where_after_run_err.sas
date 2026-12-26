/* expect-rc: 1
 * GAP-comparerest: a WHERE ALSO statement after the first RUN of an open PROC GLM is an
 * ERROR in SAS 9.4 ("The procedure has disabled changes to the WHERE clause that is
 * currently in effect."); here it was reported as an opensas gap. Invented data.
 */
options nocenter;
ods graphics off;
data d; do i=1 to 20; x=mod(i*7,11); y=2*x+mod(i,3); g=mod(i,2); output; end; run;
proc glm data=d; model y=x; run; where also g=1; run; quit;
