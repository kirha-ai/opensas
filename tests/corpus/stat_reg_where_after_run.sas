/* expect-rc: 1
 * GAP-comparerest: a WHERE (or WHERE ALSO) statement after the first RUN of an open PROC
 * REG is refused with "WARNING: No data sets qualify for WHERE processing." and the model
 * keeps its 20 observations (SAS 9.4 run). It was an open-code error here. Invented data.
 */
options nocenter;
ods graphics off;
data d; do i=1 to 20; x=mod(i*7,11); y=2*x+mod(i,3); g=mod(i,2); output; end; run;
proc reg data=d; model y=x; run; where also g=1; run; where g=0; run; quit;
