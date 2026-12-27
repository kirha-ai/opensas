/* GAP-sysinfometa: PROC MEANS IDGROUP with a FREQ statement. Real SAS 9.4:
   IDGROUP selects among the observations once each (FREQ only replicates them
   for the statistics), skips an observation whose FREQ is missing or below 1,
   and _OBS_ keeps the physical observation number. _FREQ_ is the FREQ sum. */
data h; input g $ x y f; datalines;
a 1.5 2.5 2
a 2.5 3.5 0
a 3.5 4.5 1
b 3.5 4.5 3
b . 5.5 1
b 9 9 .
;
run;
proc means data=h noprint nway; class g; var x; freq f;
  output out=k1 idgroup(obs out[3](x y)=) max(x)=mx; run;
proc print data=k1 noobs; run;
proc means data=h noprint nway; class g; var x; freq f;
  output out=k2 idgroup(max(x) obs out[2](x y)=); run;
proc print data=k2 noobs; run;
