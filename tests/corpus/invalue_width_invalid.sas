/* GAP-missingrest: a reference to an INVALUE informat with a width outside
   its MIN= to MAX= is SAS 9.4 M9's "ERROR 499-185: Width specified for
   informat MM is invalid." and the step does not run (mm7. with MAX=6).
   expect-rc: 1 */
proc format; invalue mm (min=2 max=6) 'a'=1; run;
data t; input a mm7.; datalines;
1234567
;
