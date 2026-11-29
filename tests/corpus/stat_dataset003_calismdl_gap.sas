/* expect-rc: 2
 * STAT-DATASET-003: TYPE=CALISMDL (S154 p. 10884) is the PROC CALIS model
 * specification data set (INMODEL=/OUTMODEL=), owned by STAT-CALIS-001 and
 * STAT-CALIS-028. Until then INMODEL= must fail visibly (D-009 gap), never be
 * ignored. Invented data.
 */
data raw; input x y @@; datalines;
1 2 2 3 3 5 4 4 5 7 6 6
;
data mdl(type=calismdl); length _type_ $8 _name_ $8 _var1_ $8 _var2_ $8; _type_='PATH'; _name_='b'; _var1_='y'; _var2_='x'; _estim_=.; run;
proc calis data=raw inmodel=mdl; run;
